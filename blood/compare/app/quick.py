"""Runs app/quick_proof.blood on drafts and on a writing folder, with made-up notes in a temporary folder.

  python3 compare/app/quick.py [PICTURES]    from blood/; copies the pictures there
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]


def run(folder):
    out = root / "out" / ("quick-notes" if folder else "quick-drafts")
    env = dict(os.environ, INKLING_MAC_OUT=str(out), INKLING_SNAPSHOTS="YES", INKLING_FAKE_AI="1", INKLING_QUICK_PROOF="1",
               INKLING_BUNDLE_ID="com.tobygodat.inkling." + ("noteproof" if folder else "quickproof"), INKLING_DATA_FOLDER="Inkling Blood")
    subprocess.run(["./build.sh", "mac"], cwd=root, env=env, check=True, stdout=subprocess.DEVNULL)
    work = Path(tempfile.mkdtemp(prefix="inkling-notes.", dir="/private/tmp"))
    try:
        data = work / "Data"
        (data / "documents").mkdir(parents=True)
        (data / "documents" / "draft.md").write_text("# First draft\n\nThis stays.\n")
        if folder:
            (work / "Field notes").mkdir()
            (work / "Field notes" / "Field guide.md").write_text("# Field guide\n")
        # Zombies: a message to a freed object ends the run instead of sometimes working.
        done = subprocess.run([out / "Inkling.app/Contents/MacOS/Inkling"], env=dict(env, INKLING_DATA_DIR=str(data), NSZombieEnabled="YES"), timeout=120)
        if len(sys.argv) > 1:
            Path(sys.argv[1]).mkdir(parents=True, exist_ok=True)
            for picture in data.glob("*.png"):
                shutil.copy(picture, sys.argv[1])
        assert (data / "documents" / "draft.md").read_text() == "# First draft\n\nThis stays.\n"
        if (data / "stopped").exists():
            print((data / "stopped").read_text())
        slowest = data / "slowest"
        print(f"{'writing folder' if folder else 'drafts'}: slowest save {float(slowest.read_text()) if slowest.exists() else 0:.2f} s after typing")
        return done.returncode
    finally:
        shutil.rmtree(work)


codes = {name: run(folder) for name, folder in [("drafts", False), ("writing folder", True)]}
print(codes)
sys.exit(any(codes.values()))
