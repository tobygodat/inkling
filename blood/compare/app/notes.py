import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
out = root / "out" / "notes"
binary = out / "Inkling.app" / "Contents" / "MacOS" / "Inkling"
env = dict(os.environ, INKLING_BUNDLE_ID="com.tobygodat.inkling.noteproof",
           INKLING_MAC_OUT=str(out), INKLING_SNAPSHOTS="YES", INKLING_FAKE_AI="1",
           INKLING_NOTE_PROOF="1", INKLING_DATA_FOLDER="Inkling Blood")


def run(data):
    subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data)), timeout=90, check=True)


def browse(work):
    data = work / "Data"
    docs = data / "documents"
    docs.mkdir(parents=True)
    draft = docs / "draft.md"
    draft.write_bytes(b"# First draft\n\nThis stays in Inkling.\n")
    vault = work / "Field notes"
    for folder in ["Essays", "Essays/Ideas", "Reading", "Trips"]:
        (vault / folder).mkdir(parents=True)
    note = vault / "Essays" / "A walk at dusk.md"
    body = "# A walk at dusk\r\n\r\nA kingfisher dips below the bridge. For a moment the river turns blue.\r\n\r\nI stay on the bank until the light goes.".encode()
    note.write_bytes(body)
    (vault / "Essays" / "On paying attention.md").write_text("Attention")
    (vault / "Field guide.md").write_bytes(b"\xef\xbb\xbf---\na: b\n---\n\nA guide.\n")
    (vault / "Reading" / "Cafés.md").write_text("Café")
    before = {p: p.read_bytes() for p in vault.rglob("*") if p.is_file()}
    run(data)
    run(data)
    changed = body + b"\n\nAcross the river, a heron settles on a post."
    before[note] = b"Evening walk.\n\n" + changed + b"\n\nThe river falls quiet.\n\nNightjar."
    before[note.with_name("A walk at dusk, edited outside Inkling.md")] = changed + b"\n\nThe river glows in the moonlight."
    before[vault / "Trips" / "Sketches" / "Morning.md"] = "朝".encode()
    before[vault / "Field guide.md"] += b"crosses the grain, i dont want, which holds."
    assert {p: p.read_bytes() for p in vault.rglob("*") if p.is_file()} == before
    assert list(docs.iterdir()) == [draft] and draft.read_bytes() == b"# First draft\n\nThis stays in Inkling.\n"
    frames = out / "frames"
    frames.mkdir(exist_ok=True)
    for image in data.glob("*.png"):
        shutil.copyfile(image, frames / image.name)
    if env.get("INKLING_NOTE_FILM"):
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", "12",
                        "-i", str(data / "frame%d.jpg"), "-vf", "scale=1280:-2",
                        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-threads", "3",
                        "-movflags", "+faststart", str(out / "browse.mp4")], check=True)
    print("Mac folder: selection, filename and body search, external replacement, recents, restart, draft isolation passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
        work = Path(tmp)
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=dict(env, INKLING_DATA_DIR=str(work / "Data")), check=True)
        browse(work)
