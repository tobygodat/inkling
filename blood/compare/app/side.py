# The Mac's sidebar at its narrowest and in short windows: the agents' settings, Tab through them, a new note,
# Search Sidebar, and the width kept from one launch to the next, in a preferences domain of its own that is deleted after.
#   python3 compare/app/side.py          NOTES_BUILT=1 reuses the build
import os
import plistlib
import shutil
import subprocess
import tempfile
import uuid
from pathlib import Path

from notes import binary, env, out, root

# Every size in light and dark, with and without a search, and with the strip of what is playing, and while sync has stopped. Real Tab and Shift-Tab events, and nothing scrolls for them.
sizes = ["420x420", "520x420", "700x420", "1280x800"]
cases = [(tone, size, search, strip, stopped) for tone in ["light", "dark"] for size in sizes for search in ["", "-search"] for strip in ["", "-strip"] for stopped in ["", "-stopped"]]
order = ["parent", "read", "only", "ask", "allow", "copy", "done"]
said = ["Use parent", "Allow reading", "Only me", "Ask me first", "Agents can edit", "Copy MCP config", "Done"]


def steps():
    for tone, size, search, strip, stopped in cases:
        name = f"{tone}-{size}{search}{strip}{stopped}"
        # Playing in light, paused in dark. Nothing is heard: only the strip is up.
        yield f"set:reader.speech:{0 if not strip else 2 if tone == 'dark' else 1}"
        yield f"set:account.stopped:{1 if stopped else 0}"
        yield f"={32 if tone == 'dark' else 31} size:{size}"
        if search:
            yield "=74 type:tree.search:walk"
        yield f"focus:tree.outline pick:tree.agents shot:walk-{name}-top dump:{name} focus:tree.outline"
        yield f"reach:tab:agent.allow shot:walk-{name}-last reach:tab:tree.place"
        yield f"reach:backtab:agent.read shot:walk-{name}-back reach:backtab:1 tabs"
        yield "agent.done" + (" =74 key:escape" if search else "")


def walked(log):
    parts = log.split("\n== ")[1:]
    assert len(parts) == len(cases), log
    for part in parts:
        name, tree = part.split("\n", 1)
        been = [line.split() for line in tree.splitlines() if line.startswith(("   tab ", "   backtab "))]
        for way in ["tab", "backtab"]:
            went = [b for b in been if b[0] == way]
            at = [i for i, b in enumerate(went) if b[1].startswith("agent.")]
            # Between the first of the settings and the last, the keyboard goes nowhere else.
            went = went[at[0]:at[-1] + 1]
            # A folder with nothing of its own to give up has Use Parent switched off.
            keys = [f"agent.{key}" for key in order if key != "parent" or "agent.parent" in [b[1] for b in been]]
            assert [b[1] for b in went] == (keys if way == "tab" else keys[::-1]), (name, been)
            assert all(b[-1] == "whole" for b in went), (name, been)
        # VoiceOver has the choices in the same order, on screen or not.
        spoken = tree.split("keyboard:")[0]
        at = [spoken.find(f"“{word}") for word in said[1:]]
        assert -1 not in at and at == sorted(at) and "AXImage" not in spoken, (name, spoken)
        # A list that fills the window covers Ask, and then neither Tab nor VoiceOver finds it. Sync stopped is found while it shows.
        tabbed = [line.split()[0] for line in tree.split("-- Tab, from")[1].splitlines()[1:] if line.startswith("   ")]
        wide = int(name.split("-")[1].split("x")[0]) >= 674
        assert ("ask" in tabbed, "ask.attach" in tabbed, "“Ask”" in spoken, "“Add to question”" in spoken) == (wide,) * 4, (name, tabbed, spoken)
        assert ("account.banner" in tabbed, "“Sync stopped”" in spoken) == (name.endswith("-stopped"),) * 2, (name, tabbed, spoken)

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
        # Never the app itself, whose library and preferences are real.
        assert plistlib.loads((binary.parents[1] / "Info.plist").read_bytes())["CFBundleIdentifier"] == "com.tobygodat.inkling.noteproof"
        frames = out / "side"
        frames.mkdir(exist_ok=True)
        try:
            library = work / "access.dylib"
            subprocess.run(["clang", "-fobjc-arc", "-dynamiclib", "-framework", "AppKit", root / "compare/app/access.m", "-o", library], check=True)
            keys = dict(DYLD_INSERT_LIBRARIES=str(library), ACCESS_OUT=str(data), ACCESS_LOG=str(frames / "keys.txt"), ACCESS_STEPS=" ".join(steps()))
            for step in ["keep", "keys", "again"]:
                subprocess.run([binary], env=dict(env, INKLING_DATA_DIR=str(data), INKLING_SIDE_PROOF=step, INKLING_SIDE_SUITE=suite, **(keys if step == "keys" else {})),
                               timeout=400, check=True)
            walked((frames / "keys.txt").read_text())
        finally:
            for image in [*data.glob("side-*.png"), *data.glob("walk-*.png")]:
                shutil.copyfile(image, frames / image.name)
        assert {p: p.read_bytes() for p in vault.rglob("*.md")} == before
finally:
    subprocess.run(["defaults", "delete", suite], capture_output=True)
    (Path.home() / "Library" / "Preferences" / f"{suite}.plist").unlink(missing_ok=True)
print("Mac sidebar: narrow and short windows, Tab both ways, disabled buttons, Search Sidebar and the kept width passed")
