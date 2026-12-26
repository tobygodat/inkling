"""Replace two simulator bundles on one disposable phone, never uninstalling either."""

import filecmp
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "compare/importing"))
from bench_limits import gen_epub, gen_text_pdf
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from phone_backup import inventory

APP = "com.tobygodat.inkling.bloodproof"
GROUP = "group." + APP
STORY = "documents/handoff.md"
INDEX = "library/library.json"
TEXT = "# Handoff\n\nZürich 🪶"
PREFS = {"appearance": "dark", "inkling.readerControls": "tap", "inkling.readerMargin": 36,
         "inkling.dailyReadingMinutes": 37, "inkling.tabHaptics": False, "inkling.tabLabels": True,
         "inkling.readerProgress": False, "inkling.matchReadingPaper": True,
         "inkling.tabShortcuts": ["appearance", "archive"]}


def sim(command, *args, **environment):
    env = os.environ | {"SIMCTL_CHILD_" + k: str(v) for k, v in environment.items()}
    return subprocess.check_output(["xcrun", "simctl", command, *args], text=True, env=env, timeout=150).strip()


def install(device, bundle):
    for path, suffix in [(bundle, ""), (bundle / "PlugIns/InklingShare.appex", ".share")]:
        info = plistlib.loads((path / "Info.plist").read_bytes())
        assert info["CFBundleIdentifier"] == APP + suffix and info["InklingAppGroup"] == GROUP
    sim("install", device, bundle)
    installed = Path(sim("get_app_container", device, APP, "app"))
    assert filecmp.cmp(bundle / "Inkling", installed / "Inkling", shallow=False)
    home = Path(sim("get_app_container", device, APP, "data"))
    group = Path(sim("get_app_container", device, APP, GROUP))
    assert device in home.parts and device in group.parts
    return home, group


def launch(device, home, **extra):
    sim("launch", device, APP, INKLING_FAKE_AI=1, INKLING_TEST_SHARE=1,
        INKLING_DATA_DIR=home / "Library/Application Support/Inkling", **extra)


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value) if not isinstance(value, str) else value)


def seed(device, home, demo, fixtures):
    gen_epub(fixtures / "walden.epub", num_chapters=4)
    gen_text_pdf(fixtures / "rfc2616.pdf", num_pages=3)
    data = home / "Library/Application Support/Inkling"
    write(data / STORY, TEXT)
    write(data / "draft.md", "# Legacy\n\nOld text")
    write(data / "documents/notes.md", "# Field notes\r\n\r\n一二三")
    write(data / "settings.json", {"provider": "Gemini", "models": {"Gemini": "test-model"}, "document": "handoff"})
    write(data / "sync.json", {"device": "test", "documents": {
        "handoff": {"version": 4, "hash": hashlib.sha256(TEXT.encode()).hexdigest()}}})
    prefs = home / f"Library/Preferences/{APP}.plist"
    prefs.parent.mkdir(parents=True, exist_ok=True)
    prefs.write_bytes(plistlib.dumps(PREFS))
    launch(device, home, INKLING_DEMO=demo, INKLING_FIXTURES=fixtures)
    for _ in range(300):
        if (data / INDEX).exists() and len(json.loads((data / INDEX).read_bytes())["books"]) == 6:
            break
        time.sleep(.1)
    sim("terminate", device, APP)
    books = json.loads((data / INDEX).read_bytes())["books"]
    assert len(books) == 6 and {b["format"] for b in books} == {"Epub", "Pdf", "Article"}
    assert any(b["archived"] for b in books) and any(b["position"]["fraction"] for b in books)
    assert (data / "documents/draft.md").read_text() == "# Legacy\n\nOld text"
    book = next(b["id"] for b in books if b["format"] == "Epub")
    words = json.loads((data / f"library/books/{book}.json").read_bytes())["chapters"][0]["text"][:12]
    write(data / f"library/highlights/{book}.json", {
        "highlights": [{"chapter": 0, "start": 0, "end": len(words.encode()), "words": words, "made": 1000}],
        "removed": [{"id": "a" * 64, "at": 500}]})
    write(data / "reading-activity.json", {"days": {"20261212": {"byItem": {book: 72}, "finished": [book]}}})
    article = next(b["id"] for b in books if b["format"] == "Article")
    write(data / f"library/images/{article}/artwork-sync.json", {"checked": 42})
    write(data / "conversation.json", {"turns": [{"asked": "Where?", "context": "Desk", "answer": "Here", "made": 1}]})
    write(data / "sources.json", {"connections": [{"id": "readwise", "kind": "readwise", "name": "Readwise",
          "automatic": False, "sendProgress": False, "destination": "inbox", "lastAdded": 1,
          "documents": {"cursor": "page2", "started": 123.5}}], "destinations": {}, "defaults": {},
          "references": {}, "channels": {}, "notebooks": {}})
    shutil.copyfile(demo / "pictures/oxbow.jpg", data / "profile-photo.jpg")


def snapshot(home):
    root = home / "Library/Application Support/Inkling"
    prefs = plistlib.loads((home / f"Library/Preferences/{APP}.plist").read_bytes())
    assert all(prefs.get(k) == v for k, v in PREFS.items())
    return {str(p.relative_to(root)): p.read_bytes() for p in root.rglob("*") if p.is_file()}


def check(expected, actual):
    changes = [k for k in expected.keys() | actual.keys() if expected.get(k) != actual.get(k)]
    if "settings.json" in changes:
        assert json.loads(expected["settings.json"]) == json.loads(actual["settings.json"])
        changes.remove("settings.json")
    assert not changes, f"Unexpected file changes: {changes}"


def backup(home):
    with tempfile.TemporaryDirectory() as directory:
        export = Path(directory) / "Test.xcappdata"
        library = export / "AppData/Library"
        shutil.copytree(home / "Library/Application Support", library / "Application Support")
        (library / "Preferences").mkdir()
        shutil.copyfile(home / f"Library/Preferences/{APP}.plist",
                        library / "Preferences/com.tobygodat.inkling.dev.plist")
        summary, checksum = inventory(export)
        assert summary == (6, 1, 3, 3, 0), summary
        copy = export.with_name("Second.xcappdata")
        shutil.copytree(export, copy)
        assert inventory(copy)[1] == checksum
        print("Simulated Dev export: 6 items, 1 highlight, 3 unsynced drafts. Second copy verified.")


def edit(device, home, tests, stage):
    with tempfile.TemporaryDirectory() as build:
        subprocess.run(["xcodebuild", "test-without-building", "-xctestrun", tests, "-destination",
                        f"platform=iOS Simulator,id={device}", "-parallel-testing-enabled", "NO",
                        "-derivedDataPath", build], check=True, timeout=180,
                       env=os.environ | {"TEST_RUNNER_INKLING_STAGE": stage,
                       "TEST_RUNNER_INKLING_DATA_DIR": str(home / "Library/Application Support/Inkling")})


class Article(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/tide":
            self.send_error(404)
            return
        if not self.server.requested.is_set():
            self.server.requested.set()
            self.server.release.wait(40)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<html><title>Low tide</title><article><h1>Low tide</h1><p>"
                         + b"A pool of salt water lies between the rocks at low tide. " * 10 + b"</p></article></html>")


def rehearse(work, device, server):
    swift = work / "build/Build/Products/Release-iphonesimulator/Inkling.app"
    blood = Path("blood/out/sim/Inkling.app").resolve()
    info = plistlib.loads((blood / "Info.plist").read_bytes())
    assert info["InklingDataFolder"] == "Inkling" and not info["InklingSnapshots"]
    tests, = (work / "test/build/Build/Products").glob("Handoff_*.xctestrun")
    sim("boot", device)
    sim("bootstatus", device)
    for domain in ["com.apple.Preferences", "com.apple.keyboard.preferences"]:
        sim("spawn", device, "defaults", "write", domain, "DidShowContinuousPathIntroduction", "-bool", "true")
    home, group = install(device, swift)
    with tempfile.TemporaryDirectory() as fixtures:
        seed(device, home, work / "swift/apple/Demo", Path(fixtures))
    edit(device, home, tests, "before")
    before = snapshot(home)
    assert before[STORY] == (TEXT + "4731").encode()
    backup(home)
    url = f"http://127.0.0.1:{server.server_port}/tide"
    key = hashlib.sha256(url.encode()).hexdigest()
    link = Path(f"PendingArticles/{key}.link")
    write(group / link, url)
    print(f"Swift: {len(before)} files with a saved, unsynced edit and one pending link")
    home, group = install(device, blood)
    check(before, snapshot(home))
    launch(device, home)
    assert server.requested.wait(35), "Blood never requested the queued article"
    sim("terminate", device, APP)
    server.release.set()
    assert (group / link).read_text() == url
    check(before, snapshot(home))
    print("Interrupted during first launch: all original files and the pending link survived")
    edit(device, home, tests, "blood")
    after = snapshot(home)
    assert not (group / link).exists()
    new_index = json.loads(after[INDEX])
    saved = [b for b in new_index["books"] if b["id"] == key]
    assert len(saved) == 1 and saved[0]["title"] == "Low tide"
    new_index["books"].remove(saved[0])
    assert new_index == json.loads(before[INDEX])
    assert after[STORY].count(b"8526") == 1 and after[STORY].replace(b"8526", b"") == before[STORY]
    expected = before | {STORY: after[STORY], INDEX: after[INDEX]}
    for path in [f"library/books/{key}.json", f"library/originals/{key}.html"]:
        assert b"pool of salt water" in after[path]
        expected[path] = after[path]
    check(expected, after)
    print("Blood: exactly one new article, both edits and no other changes")
    home, group = install(device, swift)
    check(after, snapshot(home))
    edit(device, home, tests, "return")
    check(after, snapshot(home))
    assert not (group / link).exists()
    print(f"Swift reopened the edit and listed the new article. All {len(after)} files intact.")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Run with Python assertions enabled")
    runtime = max((r for r in json.loads(sim("list", "runtimes", "-j"))["runtimes"]
                   if r["isAvailable"] and ".iOS-" in r["identifier"]),
                  key=lambda r: tuple(map(int, r["version"].split("."))))
    print("Simulator:", runtime["name"])
    with ThreadingHTTPServer(("127.0.0.1", 0), Article) as server:
        server.requested = threading.Event()
        server.release = threading.Event()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        device = sim("create", "Inkling handoff", "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro", runtime["identifier"])
        try:
            rehearse(Path(sys.argv[1]).resolve(), device, server)
        finally:
            server.shutdown()
            subprocess.run(["xcrun", "simctl", "shutdown", device])
            sim("delete", device)
