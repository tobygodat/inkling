# How long a letter takes in the Mac app while names are offered after "[[", among 20,000 notes.
#   python3 compare/app/note_offer_speed.py [NOTES]          NOTES_BUILT=1 reuses the build
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from note_speed import idle, stats, ticks
from notes import binary, env, root

count = int(sys.argv[1]) if len(sys.argv) > 1 else 20000
first = "Tide Ice Walk Harbour Letter Garden Plan River Bridge Winter".split()
second = "report notes at dusk|table|by the water|ideas|list|for Monday|draft|reading|sketch|report".split("|")

with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
    work = Path(tmp)
    data = work / "Data"
    (data / "documents").mkdir(parents=True)
    vault = work / "Field notes"
    vault.mkdir()
    (vault / "Here.md").write_text("Here.")
    for i in range(count - 1):
        shelf = vault / f"Shelf {i // 100}"
        shelf.mkdir(exist_ok=True)
        # A fifth share their name with a note in another folder.
        name = f"{first[i % 10]} {second[i // 10 % 10]}" + ("" if i % 5 == 0 else f" {i}")
        (shelf / f"{name}.md").write_text(f"# {name}\n\n" + "A bird flies low along the water. " * 12)
    made = sum(1 for _ in vault.rglob("*.md"))
    assert made == count, made
    if "NOTES_BUILT" not in os.environ:
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=env, check=True)
    snap = ticks()
    subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_NOTE_OFFER="1"), timeout=300, check=True)
    rows = [line.split() for line in (data / "offer-timings").read_text().splitlines()]
    print(f"{made} notes in {(count - 2) // 100 + 1} folders, Mac {idle(snap):.0f}% idle, ms as median, 95th percentile, least, most")
    for kind in ["plain", "name", "folder", "close"]:
        for part, want in [("all", lambda i: True), ("first letter", lambda i: i == 0), ("after the slash", lambda i: i >= {"folder": 10, "close": 8}.get(kind, 99))]:
            some = [r for r in rows if r[1] == kind and want(int(r[2]))]
            if some:
                print(f"{kind:6} {part:15} {len(some):4} letters  whole", stats([float(r[3]) for r in some]), " finding", stats([float(r[4]) for r in some]), " offered at the end", some[-1][5])
