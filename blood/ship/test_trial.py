import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid

import trial


class Inventory(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name) / "Inkling"
        (self.folder / "documents").mkdir(parents=True)
        (self.folder / "documents/story.md").write_text("# A story\nprivate draft")
        (self.folder / "library").mkdir()
        self.index = self.folder / "library/library.json"
        self.index.write_text(json.dumps({"books": [
            {"title": "A book", "id": "abc", "format": "Epub", "added": 123}
        ]}))

    def test_beta_same_id_edits_and_new_items_print_only_titles(self):
        beta = self.folder.with_name("Inkling Blood")
        shutil.copytree(self.folder, beta)
        (beta / "documents/story.md").write_text("# A story\nprivate edit")
        (beta / "draft.md").write_text("Beta only draft\nprivate text")
        (beta / "library/highlights").mkdir()
        (beta / "library/highlights/abc.json").write_text("private marks")
        (beta / "sources.json").write_text("private catalog")
        original = trial.inventory(self.folder.parent)
        with contextlib.redirect_stdout(io.StringIO()) as log:
            main = trial.inventory(self.folder)
            trial.differences(beta, main, *trial.items(self.folder, main))
        self.assertEqual(original, trial.inventory(self.folder.parent))
        for s in ("Beta only: 1", "Beta different: 2", "A book", "A story", "Beta only draft"):
            self.assertIn(s, log.getvalue())
        for s in ("private", "abc", "sources.json", "story.md"):
            self.assertNotIn(s, log.getvalue())

    def test_damage_is_not_an_empty_library(self):
        self.index.write_bytes(b'{"books": [')
        with self.assertRaises(ValueError):
            trial.items(self.folder, trial.inventory(self.folder))
        (self.folder / "link").symlink_to(self.folder)
        with self.assertRaises(ValueError):
            trial.inventory(self.folder)

    def test_installed_beta_updater_is_separate_unless_modified(self):
        home = self.folder.parent
        script = home / ".local/share/inkling-blood/update.sh"
        script.parent.mkdir(parents=True)
        agent = home / f"Library/LaunchAgents/{trial.UPDATER}.plist"
        agent.parent.mkdir(parents=True)
        current = (trial.BLOOD / "ship/update.sh").read_bytes()
        versions = {"": current}
        git = ["git", "-C", trial.BLOOD.parent]
        commits = trial.run(*git, "log", "--min-parents=1", "--format=%H", "--", "blood/ship/update.sh")
        for rev in commits.decode().splitlines():
            versions[rev[:7]] = trial.run(*git, "show", rev + ":blood/ship/update.sh")
        with patch("subprocess.run") as launchctl:
            launchctl.return_value.returncode = 0
            launchctl.return_value.stdout = b"\tprogram = " + os.fsencode(script) + b"\n"
            for commit, data in versions.items():
                with self.subTest(commit=commit), contextlib.redirect_stdout(io.StringIO()) as log:
                    script.write_bytes(data)
                    args = [str(script)] + (["plain"] if data == current else [])
                    agent.write_bytes(plistlib.dumps({"ProgramArguments": args}))
                    trial.updater(home)
                    self.assertIn("no conflict", log.getvalue())
                    self.assertIn(commit, log.getvalue())
                    age = "same as checkout" if data == current else "older than checkout"
                    self.assertIn(f"({age})", log.getvalue())
            script.write_bytes(current + b"\n")
            with contextlib.redirect_stdout(io.StringIO()) as log:
                with self.assertRaisesRegex(ValueError, "Unrecognized"):
                    trial.updater(home)
            for detail in (str(script), hashlib.sha256(script.read_bytes()).hexdigest(), f"{script.stat().st_size} bytes"):
                self.assertIn(detail, log.getvalue())
            script.write_bytes(current)
            launchctl.return_value.stdout = b"program = " + os.fsencode(script) + b".other\n"
            with self.assertRaisesRegex(ValueError, "Unrecognized"):
                trial.updater(home)

    def test_preflight_reports_independent_blockers_before_any_build(self):
        home = self.folder.parent
        t = trial.Trial(home, home)
        t.support.mkdir(parents=True)
        self.folder.rename(t.support / "Inkling")
        t.app.mkdir()
        with patch.object(trial, "stopped"), patch.object(trial, "inspect", return_value=({}, "test")), \
                patch.object(trial, "preferences"), patch.object(trial, "build") as build, \
                patch.object(trial, "updater", side_effect=ValueError("Unrecognized beta updater.")), \
                patch("shutil.disk_usage") as disk, patch("subprocess.run") as command, \
                patch.object(trial, "run", side_effect=[b"0 valid identities", b"blood 0.0.18\n", FileNotFoundError("clang")]), \
                contextlib.redirect_stdout(io.StringIO()) as log:
            command.return_value.stdout = b""
            disk.return_value.free = 0
            with self.assertRaises(ValueError) as error:
                t.switch()
            build.assert_not_called()
            for reason in ("Unrecognized", "free space", "signing identity", f"Need Blood {trial.BLOOD_VERSION}", "clang"):
                self.assertIn(reason, str(error.exception))
            self.assertIn("0.0.18", log.getvalue())

    def test_import_collision_stops_switch_before_build(self):
        home = self.folder.parent
        t = trial.Trial(home, home, "-")
        t.support.mkdir(parents=True)
        self.folder.rename(t.support / "Inkling")
        beta = t.support / "Inkling Blood"
        (beta / "documents").mkdir(parents=True)
        (beta / "documents/story.md").write_text("Different story")
        t.app.mkdir()
        before = trial.inventory(home)
        with patch.object(trial, "stopped"), patch.object(trial, "inspect", return_value=({}, "test")), \
                patch.object(trial, "preferences"), patch.object(trial, "build") as build, \
                patch.object(trial, "updater"), patch("shutil.which", return_value="tool"), \
                patch.object(trial, "run", side_effect=[f"blood {trial.BLOOD_VERSION}\n".encode(), b"clang"]), \
                contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(ValueError, "collision"):
                t.switch(bring_beta=True)
            build.assert_not_called()
        self.assertEqual(before, trial.inventory(home))


@unittest.skipUnless(sys.platform == "darwin" and os.getenv("INKLING_TRIAL_TEST"), "run with ship/rehearse.sh")
class MacTrial(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.swift = Path(os.environ["INKLING_TRIAL_TEST"])
        cls.cache = Path(tmp.name) / "Application Support"
        trial.build(cls.cache, "-")
        cls.driver = cls.cache / "edit"
        subprocess.run(["blood", "build", "migratedata.main", "-o", cls.driver], check=True, cwd=trial.BLOOD)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        domain = "org.example.trial-" + uuid.uuid4().hex
        self.t = trial.Trial(self.home, self.home / "Applications", "-", domain)
        self.addCleanup(subprocess.run, ["defaults", "delete", domain], capture_output=True)
        trial.run("defaults", "write", domain, "appearance", "light")
        self.t.app.parent.mkdir()
        trial.run("ditto", self.swift / "Inkling.app", self.t.app)
        self.original = trial.inventory(self.t.app)
        self.library = self.t.support / "Inkling"
        (self.library / "documents").mkdir(parents=True)
        self.draft = self.library / "documents/demo.md"
        self.draft.write_text("# A demo\noriginal\n")
        (self.library / ".hidden").write_bytes(b"preserve")
        (self.library / "settings.json").write_text('{"provider":"Claude"}')
        (self.library / "library").mkdir()
        self.books = {"demo": {"id": "demo", "title": "A book", "format": "Article", "added": 123}}
        (self.library / "library/library.json").write_text(json.dumps({"books": list(self.books.values())}))
        (self.library / "library/books").mkdir()
        (self.library / "library/books/demo.json").write_text(json.dumps(dict(self.books["demo"], chapters=[])))
        self.beta = self.t.support / "Inkling Blood"
        self.beta.mkdir()
        (self.beta / "draft.md").write_text("A different draft")
        for name in trial.STORES[1:]:
            (self.t.support / name).mkdir()
            (self.t.support / name / "demo").write_bytes(b"sound")
        self.before = trial.stores(self.t.support)
        self.beta_before = trial.inventory(self.beta)
        build = patch.object(trial, "build", self.cached_build)
        build.start()
        self.addCleanup(build.stop)
        # This Mac may have the beta updater itself, for its real home. It has a test of its own.
        beta = patch.object(trial, "updater")
        beta.start()
        self.addCleanup(beta.stop)

    def cached_build(self, stage, signer):
        for item in trial.PARTS:
            trial.run("ditto", self.cache / item, stage / item)

    def edit(self):
        commands = self.home / "ops"
        commands.write_text(json.dumps({"op": "write", "id": "demo", "text": "# A demo\nBlood edit\n"}))
        self.assertEqual(trial.run(self.driver, "run", self.library, commands), b"")
        self.assertEqual(self.draft.read_text(), "# A demo\nBlood edit\n")
        trial.run("defaults", "write", self.t.domain, "appearance", "dark")
        trial.run("defaults", "write", self.t.domain, "trialOnly", "yes")
        (self.t.support / "InklingBookAudio/demo").write_bytes(b"new sound")
        return trial.stores(self.t.support)

    def intact(self, stores):
        self.assertEqual(self.original, trial.inventory(self.t.app))
        self.assertEqual(self.beta_before, trial.inventory(self.beta))
        self.assertEqual(stores, trial.stores(self.t.support))
        trial.run("codesign", "--verify", "--strict", self.t.app)

    def test_check_switch_edit_back(self):
        initial = trial.inventory(self.home)
        with patch.object(trial, "Trial", return_value=self.t), patch.object(sys, "argv", ["trial.py", "check"]), \
                patch.dict(os.environ, clear=False):
            for key in ("INKLING_DATA_DIR", "INKLING_FAKE_AI", "INKLING_MEMORY_KEYS", "INKLING_SNAPSHOTS"):
                os.environ.pop(key, None)
            trial.main()
        self.assertEqual(initial, trial.inventory(self.home))
        self.t.switch()
        self.assertEqual(self.original, trial.inventory(self.t.slot))
        self.assertEqual(self.before, trial.stores(self.t.active / "before"))
        self.assertEqual(trial.inspect(self.t.app, "-")[0]["InklingDataFolder"], "Inkling")
        changed = self.edit()
        entry = json.loads((self.t.active / "mcp.json").read_text())
        self.assertEqual(entry["env"]["INKLING_DATA_DIR"], str(self.library))
        trial.verify_mcp(entry["command"], self.library, self.books, {"documents/demo.md": ""})
        self.t.back(False)
        trial.verify_mcp(self.swift / "inkling-mcp", self.library, self.books, {"documents/demo.md": ""})
        self.intact(changed)
        self.assertEqual(trial.preferences(self.t.domain)["appearance"], "dark")

    def seed_beta(self):
        key = "a" * 64
        row = {"id": key, "title": "A beta article", "format": "Article", "added": 321, "chapters": 1,
               "position": {"chapter": 0, "fraction": 0.5}, "position_at": 123456}
        (self.beta / "library/books").mkdir(parents=True)
        (self.beta / "library/library.json").write_text(json.dumps({"books": [row]}))
        body = dict(row, chapters=[{"text": "A beta chapter"}])
        (self.beta / f"library/books/{key}.json").write_text(json.dumps(body))
        (self.beta / "settings.json").write_text('{"provider":"Gemini"}')
        (self.beta / "sync.json").write_text('{"device":"beta","documents":{}}')
        self.beta_before = trial.inventory(self.beta)
        return {key: row, **self.books}

    def test_bring_beta_check_switch_and_back(self):
        combined = self.seed_beta()
        before = trial.inventory(self.home)
        with contextlib.redirect_stdout(io.StringIO()) as log:
            self.t.preflight()
        self.assertEqual(before, trial.inventory(self.home))
        for title in ("A beta article", "A different draft", "--bring-beta"):
            self.assertIn(title, log.getvalue())
        self.t.switch(bring_beta=True)
        self.assertEqual(self.before, trial.stores(self.t.active / "before"))
        self.assertEqual((self.library / "documents/draft.md").read_bytes(), (self.beta / "draft.md").read_bytes())
        self.assertFalse((self.library / "sync.json").exists())
        self.assertEqual((self.library / "settings.json").read_text(), '{"provider":"Claude"}')
        trial.verify_mcp(self.t.active / "inkling-mcp", self.library, combined, {"documents/draft.md": ""})
        after = trial.stores(self.t.support)
        self.t.back(False)
        trial.verify_mcp(self.swift / "inkling-mcp", self.library, combined, {"documents/draft.md": ""})
        self.intact(after)

    def test_interrupted_beta_copy_and_restore_after_library_exchange(self):
        combined = self.seed_beta()

        def interrupt(src, dst):
            dst.write(src.read(1))
            raise KeyboardInterrupt

        with patch("shutil.copyfileobj", interrupt), self.assertRaises(KeyboardInterrupt):
            self.t.switch(bring_beta=True)
        self.intact(self.before)
        self.assertFalse(self.t.active.exists())
        swap = trial.swap

        def cut(a, b):
            swap(a, b)
            raise KeyboardInterrupt

        with patch.object(trial, "swap", cut), self.assertRaises(KeyboardInterrupt):
            self.t.switch(bring_beta=True)
        self.assertEqual(self.original, trial.inventory(self.t.app))
        trial.verify_mcp(self.swift / "inkling-mcp", self.library, combined, {"documents/draft.md": ""})
        self.t.back(True)
        self.intact(self.before)

    def test_restore_checks_backup_and_saves_trial_edits(self):
        self.t.switch()
        changed = self.edit()
        backup = self.t.active / "before/Inkling/documents/demo.md"
        original = backup.read_bytes()
        backup.write_bytes(b"tampered")
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.t.back(True)
        self.assertEqual(changed, trial.stores(self.t.support))
        backup.write_bytes(original)
        self.t.back(True)
        self.intact(self.before)
        self.assertEqual(trial.preferences(self.t.domain), {"appearance": "light"})
        saved = next(self.t.support.glob("Inkling Trial Archive */recovery-*/after"))
        self.assertEqual(changed, trial.stores(saved))
        self.assertEqual(plistlib.loads((saved / "Preferences.plist").read_bytes())["appearance"], "dark")

    def test_interrupted_immediately_after_swap(self):
        swap = trial.swap

        def cut(a, b):
            swap(a, b)
            raise KeyboardInterrupt

        with patch.object(trial, "swap", cut), self.assertRaises(KeyboardInterrupt):
            self.t.switch()
        self.assertEqual(self.before, trial.stores(self.t.active / "before"))
        changed = self.edit()
        self.t.back(False)
        self.intact(changed)

    def test_install_denied_at_swap(self):
        swap = trial.swap

        def deny(a, b):
            b.parent.chmod(0o500)
            try:
                swap(a, b)
            finally:
                b.parent.chmod(0o700)

        with patch.object(trial, "swap", deny), self.assertRaises(OSError):
            self.t.switch()
        self.intact(self.before)
        self.t.back(False)
        self.intact(self.before)

    def test_low_space(self):
        with patch("shutil.disk_usage") as disk, self.assertRaisesRegex(ValueError, "free space"):
            disk.return_value.free = 1024
            self.t.switch()
        self.intact(self.before)
        self.assertFalse(self.t.active.exists())

    def test_interrupted_restore_keeps_complete_trial_copy(self):
        self.t.switch()
        changed = self.edit()
        swap = trial.swap

        def cut(a, b):
            swap(a, b)
            raise KeyboardInterrupt

        with patch.object(trial, "swap", cut), self.assertRaises(KeyboardInterrupt):
            self.t.back(True)
        after = next(self.t.active.glob("recovery-*/after"))
        self.assertEqual(changed, trial.stores(after))
        with self.assertRaisesRegex(ValueError, "Restore interrupted"):
            self.t.back(False)
        self.t.back(True)
        self.intact(self.before)
        self.assertIn(changed, [trial.stores(p) for p in self.t.support.glob("Inkling Trial Archive */recovery-*/after")])

    def newer(self):
        """A prepared update to a later build, and a library in which it read an article again."""
        folder = self.home / "prepared"
        folder.mkdir()
        for name in trial.PARTS:
            trial.run("ditto", self.cache / name, folder / name)
        app = folder / "Inkling.app"
        trial.run("plutil", "-replace", "CFBundleVersion", "-string", "20990101.0000", app / "Contents/Info.plist")
        trial.run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", "-", app)
        (folder / "build.json").write_text(json.dumps({"commit": "0" * 40, "build": "20990101.0000", "files": {
            name: trial.inventory_of(folder / name) for name in trial.PARTS}}))
        return folder

    def reread(self):
        shelf = self.library / "library"
        key = "b" * 64
        row = {"id": key, "title": "An article", "format": "Article", "added": 5, "chapters": 1,
               "position": {"chapter": 0, "fraction": 0.5}, "position_at": 9, "words": 6}
        old = {"id": key, "title": "An article", "author": None, "format": "Article", "parser": 3,
               "chapters": [{"title": None, "text": "One two three four five six"}]}
        new = dict(old, chapters=[{"title": None, "text": "One two three four five six\n\nx = 1 and more words"}])
        index = json.loads((shelf / "library.json").read_text())
        index["books"].append(row)
        (shelf / "library.json").write_text(json.dumps(index))
        mark = {"chapter": 0, "start": 29, "end": 34, "words": "x = 1", "made": 7}
        for part, value in {"books": new, "before": old, "highlights": {"highlights": [dict(mark, start=4, end=7, words="two")]},
                            "unsent": {"highlights": [mark]}, "places": {"importer": 2, "places": [], "kept": "", "steps": [
                                {"old": 0, "new": 0}, {"old": 27, "new": 27}, {"old": 28, "new": 50}]}}.items():
            (shelf / part).mkdir(exist_ok=True)
            (shelf / part / f"{key}.json").write_text(json.dumps(value))
        (shelf / f"places/{key}.pictures").write_text("6")
        return shelf, key, old

    def wait(self, *places):
        """Leaves places in `places.log`, as an app killed before the index took them in does."""
        log = bytearray(64 * 256)
        chapters = {e["id"]: e.get("chapters", 0) for e in trial.bring.index(self.library)["books"]}
        for slot, (key, fraction, at) in enumerate(places):
            line = f"{key} {chapters[key]} 0 {fraction} {at}".encode()
            total = 14695981039346656037
            for byte in line:
                total = (total ^ byte) * 1099511628211 % 2**64
            line += f" {total}\n".encode()
            log[slot * 512:slot * 512 + len(line)] = line
        (self.library / "library/places.log").write_bytes(log)

    def test_a_place_still_waiting_reaches_the_older_app(self):
        self.t.switch()
        rows = lambda: {e["id"]: e for e in trial.bring.index(self.library)["books"]}
        # No article was read again.
        self.t.install_update(self.newer())
        self.wait(("demo", 0.25, 11))
        self.t.undo()
        self.assertEqual((rows()["demo"]["position"]["fraction"], rows()["demo"]["position_at"]), (0.25, 11))
        self.assertFalse(any((self.library / "library/places.log").read_bytes()[::256]))
        # One was, and he read on in its newer text. The other place is older than the index has.
        self.t.install_update(self.home / "prepared")
        shelf, key, old = self.reread()
        self.wait((key, 0.75, 12), ("demo", 0.5, 10))
        changed = trial.stores(self.t.support)
        self.t.undo()
        self.assertEqual(json.loads((shelf / f"books/{key}.json").read_text()), old)
        self.assertEqual(rows()[key]["position_at"], 12)
        self.assertGreater(rows()[key]["position"]["fraction"], 0.98)
        self.assertEqual((rows()["demo"]["position"]["fraction"], rows()["demo"]["position_at"]), (0.25, 11))
        self.assertFalse(any((shelf / "places.log").read_bytes()[::256]))
        self.assertIn(changed, [trial.stores(p) for p in self.t.support.glob("Inkling Update Archive */undo-*/after")])
        self.t.back(False)
        trial.verify_mcp(self.swift / "inkling-mcp", self.library, {"demo": 0, key: 0}, {"documents/demo.md": ""})

    def put_back(self, shelf, key, old, changed):
        self.assertEqual(json.loads((shelf / f"books/{key}.json").read_text()), old)
        self.assertFalse((shelf / f"before/{key}.json").exists() or any((shelf / "places").glob(f"{key}.*")))
        self.assertIn("x = 1", (shelf / f"unsent/{key}.json").read_text())
        row = trial.bring.index(self.library)["books"][-1]
        self.assertAlmostEqual(row["position"]["fraction"], 25 / 28, places=4)
        kept = trial.stores(self.t.support)["Inkling"]
        for name, item in changed["Inkling"].items():
            if key not in name and name != "library/library.json" or name.startswith("library/highlights/"):
                self.assertEqual(kept[name], item)

    def test_update_check_undo(self):
        self.t.switch()
        previous = trial.inventory(self.t.app)
        folder = self.newer()
        kept = trial.inventory(self.t.active)
        initial = trial.inventory(self.home)
        self.t.update_preflight(folder)
        self.assertEqual(initial, trial.inventory(self.home))
        self.t.install_update(folder)
        self.assertEqual(self.before, trial.stores(self.t.update / "before"))
        self.assertEqual(trial.inspect(self.t.app, "-")[0]["CFBundleVersion"], "20990101.0000")
        with self.assertRaisesRegex(ValueError, "Run undo first|isn't the one"):
            self.t.update_preflight(folder)
        self.edit()
        shelf, key, old = self.reread()
        changed = trial.stores(self.t.support)
        initial = trial.inventory(self.home)
        with contextlib.redirect_stdout(io.StringIO()) as log:
            self.t.compare()
        self.assertEqual(initial, trial.inventory(self.home))
        for line in ("Books and articles: 1 before, 0 missing, 1 new", "Drafts: 1 before, 0 missing, 1 edited", "read again: 1 changed"):
            self.assertIn(line, log.getvalue())
        self.t.undo()
        self.assertEqual(previous, trial.inventory(self.t.app))
        self.assertEqual(kept, trial.inventory(self.t.active))
        self.put_back(shelf, key, old, changed)
        after = next(self.t.support.glob("Inkling Update Archive */undo-*/after"))
        self.assertEqual(changed, trial.stores(after))
        self.t.back(False)
        self.assertEqual(self.original, trial.inventory(self.t.app))

    def test_back_to_the_original_from_an_update(self):
        self.t.switch()
        self.t.install_update(self.newer())
        changed = self.edit()
        shelf, key, old = self.reread()
        changed = trial.stores(self.t.support)
        self.t.back(False)
        self.assertEqual(self.original, trial.inventory(self.t.app))
        self.put_back(shelf, key, old, changed)
        trial.verify_mcp(self.swift / "inkling-mcp", self.library, {"demo": 0, key: 0}, {"documents/demo.md": ""})

    def test_undo_restores_the_backup_on_request(self):
        self.t.switch()
        previous = trial.inventory(self.t.app)
        self.t.install_update(self.newer())
        changed = self.edit()
        self.t.undo(True)
        self.assertEqual(previous, trial.inventory(self.t.app))
        self.assertEqual(self.before, trial.stores(self.t.support))
        self.assertEqual(changed, trial.stores(next(self.t.support.glob("Inkling Update Archive */recovery-*/after"))))

    def test_update_and_undo_cut_at_each_swap(self):
        self.t.switch()
        previous = trial.inventory(self.t.app)
        folder = self.newer()
        swap = trial.swap
        for early in (True, False):
            def cut(a, b):
                if not early:
                    swap(a, b)
                raise KeyboardInterrupt

            with self.subTest(early=early):
                with patch.object(trial, "swap", cut), self.assertRaises(KeyboardInterrupt):
                    self.t.install_update(folder)
                self.t.undo()
                self.assertEqual(previous, trial.inventory(self.t.app))
                self.assertEqual(self.before, trial.stores(self.t.support))
        self.t.install_update(folder)
        shelf, key, old = self.reread()
        changed = trial.stores(self.t.support)
        for at in (1, 2, 3):
            calls = 0

            def cut(a, b):
                nonlocal calls
                calls += 1
                if at % 2:
                    swap(a, b)
                raise KeyboardInterrupt

            with patch.object(trial, "swap", cut), self.assertRaises(KeyboardInterrupt):
                self.t.undo()
            self.assertEqual(trial.bring.index(self.library)["books"][-1]["id"], key)
        self.t.undo()
        self.assertEqual(previous, trial.inventory(self.t.app))
        self.put_back(shelf, key, old, changed)

    def test_changed_update_is_refused(self):
        self.t.switch()
        folder = self.newer()
        (folder / "older").write_bytes(b"other")
        with self.assertRaisesRegex(ValueError, "changed or is incomplete"):
            self.t.install_update(folder)
        self.assertFalse(self.t.update.exists())

    def test_running_app(self):
        sleeper = self.home / "Inkling"
        trial.run("xcrun", "clang", "-x", "c", "-", "-o", sleeper,
                  input=b'#include <unistd.h>\nint main(void) {sleep(30);}\n')
        with subprocess.Popen([sleeper]) as process:
            try:
                with self.assertRaisesRegex(ValueError, "Quit both"):
                    self.t.switch()
            finally:
                process.terminate()
        self.intact(self.before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
