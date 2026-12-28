# The Mac's sidebar at its narrowest and in short windows: the agents' settings, a new note, Search Sidebar, and
# the width kept from one launch to the next, in a preferences domain of its own that is deleted after.
#   python3 compare/app/side.py          NOTES_BUILT=1 reuses the build
import os
import shutil
import subprocess
import tempfile
import uuid
from pathlib import Path

from notes import binary, env, out, root

suite = f"com.tobygodat.inkling.noteproof.side.{uuid.uuid4()}"
try:
    with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
        work = Path(tmp)
        data = work / "Data"
        (data / "documents").mkdir(parents=True)
        (data / "documents" / "draft.md").write_text("# First draft\n\nThis stays in inkling.\n")
        vault = work / "Field notes"
        for name, words in {"Essays/A walk at dusk": "A kingfisher dips below the bridge.", "Essays/On paying attention": "Attention.",
                            "Essays/Walking home": "The long way.", "Reading/Walden": "A walk round the pond.", "Field guide": "A guide.",
                            "Letters to answer": "Three.", "The harbour in winter": "It freezes in January."}.items():
            (vault / name).parent.mkdir(parents=True, exist_ok=True)
            (vault / f"{name}.md").write_text(words)
        before = {p: p.read_bytes() for p in vault.rglob("*.md")}
        if "NOTES_BUILT" not in os.environ:
            subprocess.run([root / "build.sh", "mac"], cwd=root, env=env, check=True)
        frames = out / "side"
        frames.mkdir(exist_ok=True)
        try:
            for step in ["keep", "again"]:
                subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_SIDE_PROOF=step, INKLING_SIDE_SUITE=suite), timeout=120, check=True)
        finally:
            for image in data.glob("side-*.png"):
                shutil.copyfile(image, frames / image.name)
        assert {p: p.read_bytes() for p in vault.rglob("*.md")} == before
finally:
    subprocess.run(["defaults", "delete", suite], capture_output=True)
    (Path.home() / "Library" / "Preferences" / f"{suite}.plist").unlink(missing_ok=True)
print("Mac sidebar: narrow and short windows, disabled buttons, Search Sidebar and the kept width passed")
