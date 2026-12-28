"""Try Blood in place of the Developer ID Mac app. See TRIAL.md."""

import argparse
from contextlib import contextmanager
import ctypes
import fcntl
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import time
from xml.parsers.expat import ExpatError

sys.dont_write_bytecode = True
import bring


BLOOD = Path(__file__).resolve().parents[1]
BLOOD_VERSION = re.search(r'toolchain: "([^"]+)"', (BLOOD / "workspace.blood").read_text())[1]
BUNDLE = "com.tobygodat.inkling.native"
SIGNER = "Developer ID Application: Toby Godat (Q6NAWA42Y2)"
UPDATER = "com.tobygodat.inkling-blood-update"
REVIEWED_UPDATERS = {
    "ac4c80ba004e81013a6d835c4cead090b4e36e8a63d1fd5ed2a7d6cc514da4aa": "d131c1cf",
    "6eb2321d7cd2718eb491030b7d25519de735e06b3f8bbbfcbb0e1cb9edfb5687": "a5367c7d",
    "948f425615651bd3c6fc2cf209ba06fb739035b63f287fd3c7f554c099663571": "fff13614",
    "e9625910dd92074ab35b6af277c229bc6e88b5debadf8096e7fa485bd3f23bf1": "e87aad6c",
    "446ad5c474ffdd9f77da5fe2281549c329f8b163e54e0de7b5f06d774da7746a": "83008adc",
    "ea175546b1695eee06773509bf6bf34f6e7cb411f3fd0586ebfd7e748a8f7fb5": "cc30c9b7",
    "71f76ceec27126a686b2a6ef473315947acf1d3196134017cb47041930df0863": "a32fd20c",
}
PARTS = ("Inkling.app", "inkling-mcp", "older")
STORES = ("Inkling", "InklingVoices", "InklingBookAudio")
MIB = 1024 * 1024
ERRORS = (ValueError, OSError, subprocess.SubprocessError, KeyError, TypeError, plistlib.InvalidFileException, ExpatError)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def run(*args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, **kwargs).stdout


def digest(path):
    return bring.digest(path).hex()


def inventory(root):
    files = {}

    def visit(path):
        info = path.lstat()
        key = str(path.relative_to(root))
        if stat.S_ISDIR(info.st_mode):
            files[key] = None
            for child in path.iterdir():
                visit(child)
        else:
            require(stat.S_ISREG(info.st_mode), "Found a link or special file. Inspect locally before proceeding.")
            files[key] = [info.st_size, digest(path)]

    require(root.is_dir(), f"Missing folder: {root}")
    visit(root)
    return files


def size(files):
    return sum(item[0] for item in files.values() if item)


def plain(value):
    """A library row without what was left at its default, which each app may write or leave out."""
    if isinstance(value, dict):
        return {k: v for k, v in ((k, plain(v)) for k, v in value.items()) if v}
    if isinstance(value, list):
        return [plain(v) for v in value]
    return struct.pack("f", value) if isinstance(value, float) and value else value


def waiting(shelf):
    """The books with a place that isn't in the index yet. `noted_path` in `books/library.blood` has the format."""
    log = shelf / "places.log"
    data = log.read_bytes() if log.exists() else b""
    return {data[at:].split(b" ", 1)[0].decode(errors="replace") for at in range(0, len(data), 256) if data[at]}


def stores(folder):
    return {name: inventory(folder / name) for name in STORES if os.path.lexists(folder / name)}


def space(folder, needed):
    free = shutil.disk_usage(folder).free
    print(f"Storage: {free // MIB} MiB free, need {needed // MIB} MiB including reserve")
    require(free >= needed, "Not enough free space.")


def items(folder, files):
    books = {book["id"]: book for book in bring.index(folder)["books"]}
    drafts = {}
    for name in files:
        if name == "draft.md" or (Path(name).parent == Path("documents") and name.endswith(".md")
                                  and not Path(name).name.startswith(".")):
            with (folder / name).open(encoding="utf-8") as f:
                line = next((s.strip() for s in f if s.strip()), "")
            drafts[name] = line.lstrip("#").strip()[:120]
    print(f"{folder.name}: {size(files):,} bytes, {len(books)} books and articles, {len(drafts)} drafts")
    return books, drafts


def differences(folder, main, books, drafts):
    if not os.path.lexists(folder):
        print("No separate Inkling Blood library.")
        return {}
    beta = inventory(folder)
    other, texts = items(folder, beta)
    changed = {p for p, item in beta.items() if item and main.get(p) != item}
    print(f"Beta files absent or different (including settings and local state): {len(changed)}")
    for new, label in [(True, "only"), (False, "different")]:
        titles = [book["title"] for key, book in other.items() if (key not in books) == new
                  and (books.get(key) != book or f"library/books/{key}.json" in changed
                       or f"library/highlights/{key}.json" in changed)]
        titles += [title for p, title in texts.items() if p in changed and (p not in drafts) == new]
        print(f"Beta {label}: {len(titles)}")
        for title in titles:
            print("  " + json.dumps(title or "Untitled", ensure_ascii=False))
    return beta


def preview(main, beta, bring_beta):
    print("Left out: beta settings, sign-in, sync records, history and deleted highlights.")
    try:
        plan = bring.plan(main, beta)
    except ERRORS as error:
        if bring_beta:
            raise
        print(f"--bring-beta unavailable: {error}")
        return None
    print(f"--bring-beta would add {len(plan.books)} books and articles, {len(plan.drafts)} drafts:")
    for title in plan.books + plan.drafts:
        print("  " + json.dumps(title, ensure_ascii=False))
    return plan if bring_beta and plan.files else None


def stopped():
    for line in run("ps", "-axo", "comm=").decode(errors="replace").splitlines():
        # A simulator's copy has its own data and can stay open.
        require(Path(line).name not in ("Inkling", "Inkling Blood") or "/CoreSimulator/Devices/" in line,
                f"Quit both Inkling apps and retry. Still open: {line}")


def updater(home):
    loaded = subprocess.run(["launchctl", "print", f"gui/{os.getuid()}/{UPDATER}"], capture_output=True)
    agent = home / f"Library/LaunchAgents/{UPDATER}.plist"
    if loaded.returncode and not os.path.lexists(agent):
        print("Beta updater: not installed or loaded.")
        return
    script = home / ".local/share/inkling-blood/update.sh"
    unknown = "Unrecognized beta updater. Inspect it or stop it before switching."
    require(script.is_file(), f"{unknown} Missing updater file: {script}")
    sha = digest(script)
    print(f"Beta updater: {script}, SHA-256 {sha}, {script.stat().st_size} bytes")
    require(sha in REVIEWED_UPDATERS and not script.is_symlink(), unknown)
    checkout = BLOOD / "ship/update.sh"
    local = digest(checkout) if checkout.is_file() else None
    versions = list(REVIEWED_UPDATERS)
    age = "cannot compare age: missing or unrecognized checkout updater"
    if local in versions:
        age = "same as checkout" if local == sha else (
            "older than checkout" if versions.index(sha) < versions.index(local) else "newer than checkout")
    print(f"Matches blood-main commit {REVIEWED_UPDATERS[sha]} ({age}).")
    require(agent.is_file(), unknown)
    plist = plistlib.loads(agent.read_bytes())
    program = b"program = " + os.fsencode(script)
    require(isinstance(plist, dict) and plist.get("Program", str(script)) == str(script)
            and plist.get("ProgramArguments") in ([str(script)], [str(script), "plain"], [str(script), "share"])
            and not plist.get("EnvironmentVariables")
            and (loaded.returncode or any(line.strip() == program for line in loaded.stdout.splitlines())),
            unknown)
    print("Beta updater: " + ("installed" if loaded.returncode else "loaded") + ", Inkling Blood.app only; no conflict.")


def inspect(app, signer):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    detail = subprocess.run(["codesign", "-dvv", "-r-", app], check=True, capture_output=True)
    lines = (detail.stdout + detail.stderr).decode().splitlines()
    identity = next((s[10:] for s in lines if s.startswith("Authority=")), "ad hoc" if "Signature=adhoc" in lines else "unknown")
    print(f"{app}: {info.get('CFBundleDisplayName', info.get('CFBundleName'))} "
          f"{info.get('CFBundleVersion')} ({info.get('CFBundleIdentifier')}), {identity}")
    run("codesign", "--verify", "--deep", "--strict", app)
    require(info["CFBundleIdentifier"] == BUNDLE and f"Identifier={BUNDLE}" in lines
            and info["CFBundleExecutable"] == "Inkling", "Not the shipping Mac identity.")
    if signer == "-":
        require("Signature=adhoc" in lines, "Expected the test signature.")
        return info, f'identifier "{BUNDLE}"'
    require(identity == signer and "TeamIdentifier=Q6NAWA42Y2" in lines, "Unexpected signing identity.")
    requirement = next((s.split(" => ", 1)[1] for s in lines if s.lstrip("# ").startswith("designated => ")), None)
    require(requirement, "Missing designated requirement.")
    return info, requirement


def swap(a, b):
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    if rename(os.fsencode(a), os.fsencode(b), 2) != 0:
        raise OSError(ctypes.get_errno(), "Atomic swap failed; both items remain in place.")


def build(stage, signer):
    env = dict(os.environ, INKLING_MAC_OUT=str(stage), INKLING_BUNDLE_ID=BUNDLE, INKLING_DATA_FOLDER="Inkling",
               INKLING_DISPLAY_NAME="Inkling", INKLING_BUILD=time.strftime("%Y%m%d.%H%M", time.gmtime()),
               INKLING_SNAPSHOTS="NO")
    subprocess.run(["blood", "pkg", "fetch"], cwd=BLOOD, check=True)
    subprocess.run(["./build.sh", "mac"], env=env, cwd=BLOOD, check=True)
    subprocess.run(["blood", "build", "mcp", "-o", stage / "inkling-mcp"], cwd=BLOOD, check=True)
    stamp = "--timestamp=none" if signer == "-" else "--timestamp"
    subprocess.run(["blood", "build", "older.main", "--release", "-o", stage / "older"], cwd=BLOOD, check=True)
    for path in (stage / "Inkling.app", stage / "inkling-mcp", stage / "older"):
        subprocess.run(["codesign", "--force", "--options", "runtime", stamp, "--sign", signer, path], check=True)


def prepare(folder, signer):
    """Builds an update to install later, so the app is closed only while files are copied."""
    require(not os.path.lexists(folder), f"Already there: {folder}")
    git = ["git", "-C", BLOOD.parent]
    require(not run(*git, "status", "--porcelain").strip(), "Commit or set aside local changes first.")
    commit = run(*git, "rev-parse", "HEAD").decode().strip()
    folder.mkdir(parents=True)
    build(folder, signer)
    info, _ = inspect(folder / "Inkling.app", signer)
    (folder / "build.json").write_text(json.dumps(
        {"commit": commit, "build": info["CFBundleVersion"], "files": {name: inventory_of(folder / name) for name in PARTS}}))
    print(f"Prepared {info['CFBundleVersion']} from {commit[:8]} in {folder}")


def inventory_of(path):
    return inventory(path) if path.is_dir() else [path.stat().st_size, digest(path)]


def prepared(folder, signer):
    """The update in `folder`, checked against what was built and against the app's identity."""
    build = json.loads((folder / "build.json").read_text())
    require({name: inventory_of(folder / name) for name in PARTS} == build["files"], "The prepared update was changed or is incomplete.")
    info, requirement = inspect(folder / "Inkling.app", signer)
    require(info["CFBundleVersion"] == build["build"] and info.get("InklingDataFolder") == "Inkling"
            and info.get("InklingSnapshots") is False and info.get("InklingAppGroup") == "group." + BUNDLE,
            "Incorrect Blood configuration.")
    return build, requirement


def verify_mcp(binary, folder, books, drafts):
    def call(name, **arguments):
        request = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}}
        result = subprocess.run([binary, "--stdio"], input=(json.dumps(request) + "\n").encode(),
                                env=dict(os.environ, INKLING_DATA_DIR=str(folder)), timeout=30,
                                check=True, capture_output=True)
        require(result.stderr.strip() == os.fsencode(f"inkling-mcp: reading {folder}"), "Wrong MCP directory.")
        reply = json.loads(result.stdout)["result"]
        require(not reply.get("isError"), "MCP couldn't read the library.")
        return reply["content"][0]["text"]

    if (folder / "library").is_dir():
        require([row["id"] for row in json.loads(call("list_books"))] == list(books), "MCP book index mismatch.")
    for name in drafts:
        if name != "draft.md":
            data = (folder / name).read_bytes().decode()
            require(call("read_document", document_id=Path(name).stem) == (data if data.strip() else "The document is empty."),
                    "MCP draft mismatch.")
            print("MCP verified the shipping path and a draft.")
            return
    call("list_documents")
    print("MCP verified the shipping path; no current draft to compare.")


def preferences(domain):
    result = subprocess.run(["defaults", "export", domain, "-"], capture_output=True)
    if result.returncode:
        require(domain not in run("defaults", "domains").decode().strip().split(", ")
                and not (Path.home() / f"Library/Preferences/{domain}.plist").exists(), "Cannot export settings.")
        return {}
    return plistlib.loads(result.stdout)


def snapshot(support, domain, target, before):
    target.mkdir()
    for name in before:
        run("ditto", support / name, target / name)
    prefs = target / "Preferences.plist"
    prefs.write_bytes(plistlib.dumps(preferences(domain), fmt=plistlib.FMT_BINARY))
    require(stores(target) == before == stores(support) and plistlib.loads(prefs.read_bytes()) == preferences(domain),
            "Backup mismatch or live data changed. Quit all writers and retry.")
    manifest = {"stores": before, "defaults": digest(prefs)}
    (target / "SHA256.json").write_text(json.dumps(manifest))


class Trial:
    def __init__(self, home, apps, signer=SIGNER, domain=BUNDLE):
        self.home = home
        self.support = home / "Library/Application Support"
        self.library = self.support / "Inkling"
        self.beta = self.support / "Inkling Blood"
        self.app = apps / "Inkling.app"
        self.active = self.support / "Inkling Mac Trial"
        self.slot = self.active / "Inkling.app"
        self.update = self.support / "Inkling Mac Update"
        self.signer = signer
        self.domain = domain

    def checks(self):
        blockers = []

        @contextmanager
        def check(label):
            try:
                yield
            except ERRORS as error:
                blockers.append(f"{label}: {error}")
                print(f"{label}: blocked")
            else:
                print(f"{label}: OK")

        if self.signer != "-":
            for key in ("INKLING_DATA_DIR", "INKLING_FAKE_AI", "INKLING_MEMORY_KEYS", "INKLING_SNAPSHOTS"):
                with check(key):
                    result = subprocess.run(["launchctl", "getenv", key], capture_output=True)
                    require(key not in os.environ and not result.stdout.strip(), f"Unset {key} in the shell and launchd.")
        with check("Apps stopped"):
            stopped()
        return check, blockers

    def preflight(self, bring_beta=False):
        check, blockers = self.checks()
        with check("Shipping app"):
            info, requirement = inspect(self.app, self.signer)
            require("InklingDataFolder" not in info, "Not the original shipping app.")
        current = None
        additions = None
        extra = 0
        with check("Library"):
            current = stores(self.support)
            require("Inkling" in current, "No shipping library. Check which installation you use.")
            books, drafts = items(self.library, current["Inkling"])
            beta = differences(self.beta, current["Inkling"], books, drafts)
            if beta:
                additions = preview(self.library, self.beta, bring_beta)
                if additions:
                    extra = size(current["Inkling"]) + size(beta)
        with check("Beta updater"):
            updater(self.home)
        with check("Trial folder"):
            require(not os.path.lexists(self.active), "Trial or interrupted install present. Run back first.")
        with check("Volume"):
            require(self.support.stat().st_dev == self.app.stat().st_dev, "Need one volume for the atomic swap.")
        with check("Permissions"):
            require(os.access(self.app.parent, os.W_OK) and os.access(self.support, os.W_OK), "No installation permission.")
        with check("Preferences"):
            preferences(self.domain)
        with check("Free space"):
            if current is None:
                raise ValueError(f"{shutil.disk_usage(self.support).free // MIB} MiB free; cannot size the backup.")
            space(self.support, sum(map(size, current.values())) + extra + 1024 * MIB)
        if self.signer != "-":
            with check(f"Signing identity {self.signer}"):
                require(self.signer.encode() in run("security", "find-identity", "-v", "-p", "codesigning"),
                        "No valid Developer ID signing identity.")
        with check("Blood version"):
            version = run("blood", "--version", cwd=BLOOD).decode().strip()
            print(version)
            require(version.split()[:2] == ["blood", BLOOD_VERSION], f"Need Blood {BLOOD_VERSION}.")
        with check("Xcode tools"):
            print(run("xcrun", "--find", "clang").decode().strip())
        with check("Build tools"):
            missing = [tool for tool in ("codesign", "ditto", "plutil", "curl", "python3") if not shutil.which(tool)]
            require(not missing, "Missing: " + ", ".join(missing))
        if blockers:
            raise ValueError("Blockers:\n- " + "\n- ".join(blockers))
        action = "add the listed beta items, then swap apps" if additions else "swap apps without importing"
        print(f"Plan: sign Blood as {self.signer} ({BUNDLE}), keep the entire app, defaults and {', '.join(current)} "
              f"in {self.active}, then {action}. No launch.")
        return requirement, current, books, drafts, additions, beta, extra

    def switch(self, bring_beta=False):
        requirement, current, books, drafts, additions, beta, extra = self.preflight(bring_beta)
        stage = Path(tempfile.mkdtemp(prefix=".inkling-stage-", dir=self.support))
        try:
            build(stage, self.signer)
            new = stage / "Inkling.app"
            info, replacement = inspect(new, self.signer)
            require(info["InklingDataFolder"] == "Inkling" and info["InklingSnapshots"] is False
                    and info["InklingAppGroup"] == "group." + BUNDLE, "Incorrect Blood configuration.")
            run("codesign", "--verify", "-R=" + requirement, new)
            run("codesign", "--verify", "-R=" + replacement, self.app)
            verify_mcp(stage / "inkling-mcp", self.library, books, drafts)
            entry = {"command": str(self.active / "inkling-mcp"), "args": ["--stdio"],
                     "env": {"INKLING_DATA_DIR": str(self.library)}}
            (stage / "mcp.json").write_text(json.dumps(entry, indent=2))
            space(self.support, sum(map(size, current.values())) + extra + 128 * MIB)
            stopped()
            snapshot(self.support, self.domain, stage / "before", current)
            if additions:
                combined = stage / "combined"
                run("ditto", stage / "before/Inkling", combined)
                require(inventory(combined) == current["Inkling"], "Staging copy mismatch.")
                require(inventory(self.beta) == beta, "Beta library changed. Retry.")
                additions.apply(combined)
                merged = inventory(combined)
                require(all(merged.get(k) == v for k, v in current["Inkling"].items() if k != str(bring.INDEX)),
                        "Import changed existing files.")
                verify_mcp(stage / "inkling-mcp", combined, *items(combined, merged))
            (stage / "apps.json").write_text(json.dumps({"old": inventory(self.app), "new": inventory(new)}))
            stopped()
            stage.rename(self.active)
        finally:
            if stage.exists():
                shutil.rmtree(stage)
        os.sync()
        if additions:
            require(inventory(self.beta) == beta and inventory(self.library) == current["Inkling"],
                    "Library changed during import. Run back before retrying.")
            stopped()
            swap(self.active / "combined", self.library)
            os.sync()
        stopped()
        swap(self.slot, self.app)
        print(f"Blood installed. Kept the original in {self.active}. Local agent entry: {self.active / 'mcp.json'}")

    def update_preflight(self, folder):
        check, blockers = self.checks()
        found = requirement = None
        with check("Installed app"):
            require(self.active.is_dir(), "No Blood app in place of the original. Use switch.")
            require(inventory(self.app) == json.loads((self.active / "apps.json").read_text())["new"],
                    "The installed app isn't the one the trial put there.")
            _, requirement = inspect(self.app, self.signer)
        with check("Prepared update"):
            build, replacement = prepared(folder, self.signer)
            require(requirement, "No installed app to compare it with.")
            run("codesign", "--verify", "-R=" + requirement, folder / "Inkling.app")
            run("codesign", "--verify", "-R=" + replacement, self.app)
        with check("Library"):
            current = stores(self.support)
            require("Inkling" in current, "No shipping library.")
            books, drafts = items(self.library, current["Inkling"])
            found = current, books, drafts
        with check("Beta updater"):
            updater(self.home)
        with check("Update folder"):
            require(not os.path.lexists(self.update), "An update is already in place or was cut short. Run undo first.")
        with check("Volume"):
            require(self.support.stat().st_dev == self.app.stat().st_dev, "Need one volume for the atomic swap.")
        with check("Permissions"):
            require(os.access(self.app.parent, os.W_OK) and os.access(self.support, os.W_OK), "No installation permission.")
        with check("Preferences"):
            preferences(self.domain)
        with check("Free space"):
            require(found, "Cannot size the backup.")
            # The backup, and later the copy and backup undo makes.
            space(self.support, 3 * sum(map(size, found[0].values())) + 1024 * MIB)
        if blockers:
            raise ValueError("Blockers:\n- " + "\n- ".join(blockers))
        print(f"Plan: back up the library and settings to {self.update}, then swap in {build['build']} ({build['commit'][:8]}). No launch.")
        return found

    def install_update(self, folder):
        current, books, drafts = self.update_preflight(folder)
        began = time.monotonic()
        stage = Path(tempfile.mkdtemp(prefix=".inkling-stage-", dir=self.support))
        try:
            for name in (*PARTS, "build.json"):
                run("ditto", folder / name, stage / name)
            prepared(stage, self.signer)
            verify_mcp(stage / "inkling-mcp", self.library, books, drafts)
            entry = {"command": str(self.update / "inkling-mcp"), "args": ["--stdio"],
                     "env": {"INKLING_DATA_DIR": str(self.library)}}
            (stage / "mcp.json").write_text(json.dumps(entry, indent=2))
            stopped()
            snapshot(self.support, self.domain, stage / "before", current)
            (stage / "apps.json").write_text(json.dumps({"old": inventory(self.app), "new": inventory(stage / "Inkling.app")}))
            stopped()
            stage.rename(self.update)
        finally:
            if stage.exists():
                shutil.rmtree(stage)
        os.sync()
        stopped()
        swap(self.update / "Inkling.app", self.app)
        print(f"Updated in {time.monotonic() - began:.0f} s. Backup and the previous app: {self.update}")

    def put_back(self):
        """Readies the library for an older app, on a copy, then swaps it in: the articles read again get
        their first text, and the index the places that wait in `places.log`."""
        work = Path(tempfile.mkdtemp(prefix="undo-", dir=self.update))
        live = stores(self.support)
        space(self.support, 2 * sum(map(size, live.values())) + 128 * MIB)
        snapshot(self.support, self.domain, work / "after", live)
        print(f"Kept all work since the update in {work / 'after'}", flush=True)
        shelf = self.library / "library"
        reread = {p.stem for p in (shelf / "before").glob("*.json")}
        moved = waiting(shelf)
        if not reread and not moved:
            print("No article was read again. The library stays as it is.")
            return
        copy = work / "library"
        run("ditto", work / "after/Inkling", copy)
        done = json.loads(run(self.update / "older", copy / "library"))
        was, now = live["Inkling"], inventory(copy)
        require(done["articles"] == len(reread) and not any((copy / "library/before").glob("*.json")),
                "Some articles couldn't be put back. The library is unchanged.")
        require(not waiting(copy / "library"), "A reading place couldn't be kept. The library is unchanged.")
        for key in reread:
            require(now.get(f"library/books/{key}.json") == was[f"library/before/{key}.json"], "An article came back different.")
        theirs = {f"library/{part}/{key}{end}" for key in reread for part, end in
                  (("books", ".json"), ("before", ".json"), ("places", ".json"), ("places", ".began"), ("places", ".pictures"), ("unsent", ".json"))}
        theirs |= {str(bring.INDEX), "library/places.log"}
        require(all(was.get(k) == now.get(k) for k in was.keys() | now.keys() if k not in theirs), "Other files changed. Nothing was swapped.")
        def fixed(row):
            free = {"position", "words"} if row["id"] in reread else set()
            free |= {"position", "position_at"} if row["id"] in moved else set()
            return plain({k: v for k, v in row.items() if k not in free})

        lists = [bring.index(d)["books"] for d in (self.library, copy)]
        rows = [[fixed(e) for e in books] for books in lists]
        require(rows[0] == rows[1] and all(a.get("position_at", 0) <= b.get("position_at", 0) for a, b in zip(*lists)),
                "The library's list changed. Nothing was swapped.")
        stopped()
        require(inventory(self.library) == was, "The library changed meanwhile. Retry.")
        swap(copy, self.library)
        os.sync()
        print(f"Articles back in their first text: {done['articles']}. Highlights only the newer text has: {done['waiting']}, kept but not shown.")

    def undo(self, restore=False):
        stopped()
        require(self.update.is_dir() and not self.update.is_symlink(), "No update to undo.")
        require(restore or not (self.update / "restoring").exists(), "Restore interrupted. Retry undo --restore.")
        slot = self.update / "Inkling.app"
        apps = json.loads((self.update / "apps.json").read_text())
        installed, spare = inventory(self.app), inventory(slot)
        switched = installed == apps["new"] and spare == apps["old"]
        require(switched or (installed == apps["old"] and spare == apps["new"]),
                "App checksum mismatch. Inspect both copies before proceeding.")
        inspect(slot if switched else self.app, self.signer)
        if restore:
            self.restore(self.update)
        else:
            self.put_back()
        if switched:
            stopped()
            swap(slot, self.app)
        archive = self.support / ("Inkling Update Archive " + os.urandom(6).hex())
        self.update.rename(archive)
        print(f"Previous build in place. {'Restored backup' if restore else 'Kept live data and settings'}. Archive: {archive}")

    def compare(self):
        """After an update: what of the backup is still there. Counts only, and changes nothing."""
        before = self.update / "before"
        manifest = json.loads((before / "SHA256.json").read_text())
        apps = json.loads((self.update / "apps.json").read_text())
        require(inventory(self.app) == apps["new"], "The updated app isn't in place.")
        inspect(self.app, self.signer)
        require(stores(before) == manifest["stores"], "Backup checksum mismatch.")
        print("Backup: intact")
        was, now = manifest["stores"]["Inkling"], inventory(self.library)
        old, new = ({e["id"]: e for e in bring.index(d)["books"]} for d in (before / "Inkling", self.library))
        shelf = self.library / "library"
        read = lambda p: json.loads(p.read_text()) if p.exists() else {}
        gone = marks = taken = 0
        for path in (before / "Inkling/library/highlights").glob("*.json"):
            old_marks, new_marks = read(path), read(shelf / "highlights" / path.name)
            kept = new_marks.get("highlights", [])
            taken += len({r["id"] for r in new_marks.get("removed", [])} - {r["id"] for r in old_marks.get("removed", [])})
            for h in old_marks["highlights"]:
                marks += 1
                gone += h not in kept
        drafts = [k for k in was if k.startswith("documents/") and k.endswith(".md") and "/." not in k]
        places = [read(p) for p in (shelf / "places").glob("*.json")]
        print(f"Books and articles: {len(old)} before, {len(old.keys() - new.keys())} missing, {len(new.keys() - old.keys())} new")
        print(f"Highlights: {marks} before, {gone} missing, {taken} removed in an app since")
        print(f"Drafts: {len(drafts)} before, {sum(k not in now for k in drafts)} missing, {sum(k in now and was[k] != now[k] for k in drafts)} edited")
        print(f"Articles read again: {len(list((shelf / 'before').glob('*.json')))} changed, {sum(bool(p.get('kept')) for p in places)} left as they were")
        for name in STORES[1:]:
            if name in manifest["stores"]:
                live = inventory(self.support / name) if (self.support / name).is_dir() else {}
                print(f"{name}: {sum(k not in live for k in manifest['stores'][name])} files missing")
        print("Something missing can be something you deleted since. The backup still has it.")

    def restore(self, active):
        before = active / "before"
        manifest = json.loads((before / "SHA256.json").read_text())
        prefs = before / "Preferences.plist"
        saved = manifest["stores"]
        require("Inkling" in saved and saved == stores(before) and digest(prefs) == manifest["defaults"],
                "Backup checksum mismatch. Nothing restored.")
        live = stores(self.support)
        space(self.support, sum(map(size, live.values())) + sum(map(size, saved.values())) + 128 * MIB)
        recovery = Path(tempfile.mkdtemp(prefix="recovery-", dir=active))
        snapshot(self.support, self.domain, recovery / "after", live)
        for name in saved:
            run("ditto", before / name, recovery / name)
        require(stores(recovery) == saved, "Restore copy mismatch.")
        print(f"Kept all pre-restore work in {recovery / 'after'}", flush=True)
        (active / "restoring").touch()
        os.sync()
        for name in STORES:
            stopped()
            src, dst = recovery / name, self.support / name
            if name in saved and name in live:
                swap(src, dst)
            elif name in saved:
                src.rename(dst)
            elif name in live:
                dst.rename(src)
        stopped()
        old = plistlib.loads(prefs.read_bytes())
        if preferences(self.domain):
            run("defaults", "delete", self.domain)
        if old:
            run("defaults", "import", self.domain, prefs)
        require(stores(self.support) == saved, "Restored files differ. Keep backups and retry with --restore.")
        require(preferences(self.domain) == old, "Restored preferences differ. Keep backups and retry with --restore.")

    def back(self, restore):
        stopped()
        require(self.active.is_dir() and not self.active.is_symlink(), "No active trial.")
        if os.path.lexists(self.update):
            self.undo()
        require(restore or not (self.active / "restoring").exists(), "Restore interrupted. Retry back --restore.")
        apps = json.loads((self.active / "apps.json").read_text())
        installed, spare = inventory(self.app), inventory(self.slot)
        switched = installed == apps["new"] and spare == apps["old"]
        require(switched or (installed == apps["old"] and spare == apps["new"]),
                "App checksum mismatch. Inspect both copies before proceeding.")
        inspect(self.slot if switched else self.app, self.signer)
        if restore:
            self.restore(self.active)
        if switched:
            stopped()
            swap(self.slot, self.app)
        archive = self.support / ("Inkling Trial Archive " + os.urandom(6).hex())
        self.active.rename(archive)
        print(f"Original app in place. {'Restored backup' if restore else 'Kept live data and settings'}. Archive: {archive}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["check", "switch", "back", "prepare", "update", "undo"])
    parser.add_argument("folder", nargs="?", type=Path, help="prepare or update: the folder of the prepared update")
    parser.add_argument("--check", action="store_true", help="with update only: check everything and change nothing")
    parser.add_argument("--restore", action="store_true", help="with back or undo: restore files and defaults too")
    parser.add_argument("--bring-beta", action="store_true", help="check or switch: include beta-only books and drafts")
    args = parser.parse_args()
    if args.restore and args.action not in ("back", "undo"):
        parser.error("--restore requires back or undo")
    if bool(args.folder) != (args.action in ("prepare", "update")):
        parser.error("prepare and update, and only they, take a folder")
    if args.check and args.action != "update":
        parser.error("--check requires update")
    if args.bring_beta and args.action not in ("check", "switch"):
        parser.error("--bring-beta requires check or switch")
    require(sys.platform == "darwin" and os.getuid() != 0, "Run as your normal Mac user.")
    require(platform.machine() == "arm64" and int(platform.mac_ver()[0].split(".")[0]) >= 26, "Need Apple silicon and macOS 26+.")
    os.umask(0o077)
    os.environ["PATH"] = f"{Path.home()}/.blood/bin:" + os.environ["PATH"]
    if args.action == "prepare":
        prepare(args.folder.absolute(), SIGNER)
        return
    trial = Trial(Path.home(), Path("/Applications"))
    lock = os.open(trial.support, os.O_RDONLY)
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    if args.action == "back":
        trial.back(args.restore)
        return
    if args.action == "undo":
        trial.undo(args.restore)
    elif args.action == "update" and not args.check:
        trial.install_update(args.folder.absolute())
    elif args.action == "update":
        trial.update_preflight(args.folder.absolute())
        print("Check only. Nothing changed.")
    elif args.action == "check" and os.path.lexists(trial.update):
        trial.compare()
        print("Check only. Nothing changed.")
    elif args.action == "check":
        trial.preflight(args.bring_beta)
        print("Check only. Nothing changed.")
    else:
        trial.switch(args.bring_beta)


if __name__ == "__main__":
    try:
        main()
    except ERRORS as e:
        sys.exit(f"Stopped: {e}. Keep backups and check the trial state before opening either app.")
