# Links between notes in the Mac app: opened by a click, offered while typing, made, and kept through a rename and a move.
#   python3 compare/app/note_links.py          NOTES_BUILT=1 reuses the build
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
    (vault / "Essays" / "A walk at dusk.md").write_text("# A walk at dusk\n\nA kingfisher dips below the bridge.")
    (vault / "The harbour in winter.md").write_text(
        "# The harbour in winter\n\nIt freezes in January, and the ferries stop. I wrote about the light in [[A walk at dusk]], and the hours are in the "
        "[tide table](Tides.md)\n\nThe bird book is at https://kingfisher.org/a_(b), and the depths go in [[Ice reports]].\n\n"
        "See its [guide](https://kingfisher.org/guide#nests), [map](https://kingfisher.org/map?at=1,2&zoom=3#north) and [list](<https://kingfisher.org/list?of=birds#a_(b)>).")
    (vault / "Essays" / "Rivers").mkdir()
    (vault / "Essays" / "Rivers" / "Rivers.md").write_text("[[./Nearby]]\n\n[[../Upstream]]\n\n[[Essays/.]]\n")
    (vault / "Tides.md").write_text("Four by the tide table.")
    (vault / "Packing.md").write_text("- [ ] The [[Tides]] table\n- [x] Boots\n")
    (vault / "Walls by the water.md").write_text("Stone.")
    if "NOTES_BUILT" not in os.environ:
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=env, check=True)
    code = subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_NOTE_LINKS="1"), timeout=120).returncode
    frames = out / "links"
    frames.mkdir(exist_ok=True)
    for image in data.glob("link-*.png"):
        shutil.copyfile(image, frames / image.name)
    if code:
        for p in sorted(vault.rglob("*.md")):
            print(p.relative_to(vault), repr(p.read_text()))
        print((data / "link-stop.txt").read_text())
        raise SystemExit(f"stopped at {code}")
    assert sorted(p.relative_to(vault).as_posix() for p in vault.rglob("*.md")) == [
        "Essays/A walk at dawn.md", "Essays/Rivers/Packing.md", "Essays/Rivers/Rivers.md", "Essays/Rivers/Upstream.md", "Essays/Tides.md", "Ice reports.md", "Low water.md", "Packing.md", "The harbour in winter.md", "Walls by the water.md"]
    print("Mac links: clicks, the way back, names offered, a new note, a rename under his typing, a move, boxes ticked and notes made beside a note, renamed and moved passed")
