# What leads to a note, at the foot of its page in the Mac app: the links, the names, one made a link, and Back.
#   python3 compare/app/note_leads.py          NOTES_BUILT=1 reuses the build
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
    (vault / "Essays" / "A walk at dusk.md").write_text(
        "# A walk at dusk\n\nA kingfisher dips below the bridge, and the river takes the last of the light with it.")
    (vault / "The harbour in winter.md").write_text(
        "# The harbour in winter\n\n" + "It freezes in January, and the ferries stop.\n\n" * 60
        + "I wrote about the light here in [[A walk at dusk]], the year before the bridge was closed for good.\n\n"
        + "Nobody crosses now.\n\n" * 30)
    (vault / "Birds I have seen.md").write_text("- [x] The kingfisher, on [[A walk at dusk|the walk]] by the old bridge")
    (vault / "Letters.md").write_text("You asked about a walk at DUSK, and I never answered.")
    (vault / "Plans for spring.md").write_text("Finish **A walk at dusk** and send it to Maya before the clocks change.")
    (vault / "Tides.md").write_text("# Tides\n\n" + "The water comes back twice a day, whatever else happens.\n\n" * 80)
    (vault / "Long.md").write_text("# Long\n\n" + "".join(f"{n}. " + "The path goes on along the bank, past the lock. " * (n % 7 + 1) + "\n\n" for n in range(600)))
    for name, times in (("Walks", 6), ("Trek", 90)):
        north = "North of the river there is only the path, and the reeds beside it.\n\n" * times * 3
        south = "South of it the road begins, and with it the noise.\n\n" * times
        (vault / f"{name}.md").write_text(f"# {name}\n\nWhere I went.\n\n## North\n\n{north}### The lock\n\n{north}## South\n\n{south}"
                                          + ("On the way back I took one of the [[Ferries]].\n\n" if name == "Walks" else "") + f"{south}The last of it.")
        (vault / f"Way to {name}.md").write_text(f"All of it is in [[{name}]].")
    (vault / "Ferries.md").write_text("They stop in January.")
    (vault / "Days").mkdir()
    (vault / "Way.md").write_text("All of it is in [[Long]].")
    for n in range(50):
        (vault / "Days" / f"Day {n + 1}.md").write_text(f"High water at {n % 12 + 1} by the [[Tides]].")
    if "NOTES_BUILT" not in os.environ:
        subprocess.run([root / "build.sh", "mac"], cwd=root, env=env, check=True)
    code = subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_NOTE_LEADS="1"), timeout=180).returncode
    frames = out / "leads"
    frames.mkdir(exist_ok=True)
    for image in data.glob("leads*.png"):
        shutil.copyfile(image, frames / image.name)
    if code:
        for p in sorted(vault.rglob("*.md")):
            if p.parent.name != "Days":
                print(p.relative_to(vault), repr(p.read_text()[:300]))
        if (data / "leads-stop.txt").exists():
            print((data / "leads-stop.txt").read_text())
        raise SystemExit(f"stopped at {code}")
    print("Mac leads: the links, the names, one made a link, the place it opens at and the way back passed")
