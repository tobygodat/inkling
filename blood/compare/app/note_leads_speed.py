# How long what leads to a note takes among 20,000 made-up notes, in the Mac app.
#   python3 compare/app/note_leads_speed.py [notes]          NOTES_BUILT=1 reuses the build
import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

from note_speed import idle, ticks
from notes import binary, env, root

n = int(sys.argv[1]) if len(sys.argv) > 1 else 20000
with tempfile.TemporaryDirectory(prefix="inkling-notes.", dir="/private/tmp") as tmp:
    work = Path(tmp)
    data = work / "Data"
    (data / "documents").mkdir(parents=True)
    vault = work / "Field notes"
    vault.mkdir()
    for name in ["Tides", "Water", "Quiet page"]:
        (vault / f"{name}.md").write_text(f"# {name}\n\nShort.")
    # Every note says "water". A quarter link to Tides, and each links to the one before it.
    for i in range(n):
        f = vault / f"Shelf {i // 100}" / f"Page {i}.md"
        if not i % 100:
            f.parent.mkdir()
        body = f"# Page {i}\n\n" + "A bird flies low along the river, and it is late. " * 38 + "\n\n"
        body += f"Then the water came, after [[Page {max(0, i - 1)}]].\n\n" + (f"High by the [[Tides]] at {i}.\n\n" if i % 4 == 0 else "")
        f.write_text(body + "The bank is quiet again until the light goes. " * 42)
    if "NOTES_BUILT" not in os.environ:
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=env, check=True)
    snap = ticks()
    code = subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_LEADS_BENCH="1"), timeout=900).returncode
    if code:
        raise SystemExit(f"stopped at {code}")
    print(f"{n} notes, the Mac {idle(snap):.0f}% idle. Milliseconds: median, most")
    times = {}
    for line in (data / "leads-times").read_text().splitlines():
        *what, took = line.split("|")
        times.setdefault(tuple(what), []).append(float(took))
    for (what, path, rows, linked, named), took in times.items():
        found = f", {linked} link and {named} say it" if what == "find" else ""
        print(f"{what:6} {path}, {rows} rows{found}: {statistics.median(took):.2f}, {max(took):.2f}")
