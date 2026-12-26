import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

from phone_backup import inventory


class Backup(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.export = Path(work.name) / "Dev.xcappdata"
        library = self.export / "AppData/Library"
        prefs = library / "Preferences/com.tobygodat.inkling.dev.plist"
        prefs.parent.mkdir(parents=True)
        prefs.write_bytes(plistlib.dumps({"appearance": "system"}))
        self.root = library / "Application Support/Inkling"
        self.draft = self.root / "documents/private.md"
        self.draft.parent.mkdir(parents=True)
        self.draft.write_bytes(b"Text\r\n")
        base = {"hash": hashlib.sha256(self.draft.read_bytes()).hexdigest(), "version": 3}
        (self.root / "sync.json").write_text(json.dumps({"documents": {"private": base, "gone": base}}))

    def test_same_export_and_changed_copy(self):
        summary, checksum = inventory(self.export)
        self.assertEqual(summary, (0, 0, 1, 0, 1))
        copy = self.export.with_name("Archive.xcappdata")
        shutil.copytree(self.export, copy)
        self.assertEqual(inventory(copy), (summary, checksum))
        self.draft.write_bytes(b"Changed")
        self.assertEqual(inventory(self.export)[0], (0, 0, 1, 1, 1))
        cmd = [sys.executable, "-B", Path(__file__).with_name("phone_backup.py"), self.export, "--expect", checksum]
        result = subprocess.run(cmd, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(b"private", result.stderr + result.stdout)

    def test_incomplete_export_never_passes(self):
        index = self.root / "library/library.json"
        index.parent.mkdir()
        missing = {"id": "a" * 64, "format": "Pdf", "title": "Missing", "added": 1}
        for value in ["{", json.dumps({"books": [missing]})]:
            index.write_text(value)
            with self.assertRaises(ValueError):
                inventory(self.export)
        index.unlink()
        self.draft.rename(self.root / "draft.md")
        with self.assertRaises(ValueError):
            inventory(self.export)
        (self.root / "draft.md").rename(self.draft)
        (self.root / "external").symlink_to(self.draft)
        with self.assertRaises(ValueError):
            inventory(self.export)


if __name__ == "__main__":
    unittest.main()
