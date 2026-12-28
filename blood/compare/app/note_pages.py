# Notes that hold notes in the Mac app: made, dropped, renamed and opened in the tree.
#   python3 compare/app/note_pages.py          INKLING_NOTE_FILM=1 films it too, NOTES_BUILT=1 reuses the build
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from notes import binary, env, out, root

with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
    work = Path(tmp)
    data = work / "Data"
    (data / "documents").mkdir(parents=True)
    vault = work / "Field notes"
    (vault / "Essays").mkdir(parents=True)
    (vault / "Essays" / "A walk at dusk.md").write_text("A kingfisher dips below the bridge.")
    words = "# The harbour in winter\n\nIt freezes in January, and the ferries stop."
    (vault / "The harbour in winter.md").write_text(words)
    (vault / "Tides.md").write_text("Four by the tide table.")
    if "NOTES_BUILT" not in os.environ:
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=env, check=True)
    subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_NOTE_PAGES="1"), timeout=120, check=True)
    assert {p.relative_to(vault).as_posix(): p.read_text() for p in vault.rglob("*.md")} == {
        "Essays/A walk at dusk.md": "A kingfisher dips below the bridge.",
        "The frozen harbour/The frozen harbour.md": words,
        "The frozen harbour/Ice reports/Ice reports.md": "Three centimetres by the pier.",
        "The frozen harbour/Ice reports/Tides.md": "Four by the tide table."}
    frames = out / "pages"
    frames.mkdir(exist_ok=True)
    for image in data.glob("page-*.png"):
        shutil.copyfile(image, frames / image.name)
    if env.get("INKLING_NOTE_FILM"):
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", "12", "-i", str(data / "frame%d.jpg"),
                        "-vf", "scale=1280:-2", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-threads", "3",
                        "-movflags", "+faststart", str(out / "pages.mp4")], check=True)
    print("Mac tree: a first page, a drop on a note, a rename with its pages and opening its words passed")
