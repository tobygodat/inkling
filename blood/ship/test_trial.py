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

    def cached_build(self, stage, signer):
        for item in ("Inkling.app", "inkling-mcp"):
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
