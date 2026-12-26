import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest

import bring


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(value if isinstance(value, bytes) else json.dumps(value).encode())


def contents(root):
    return {p.relative_to(root): p.read_bytes() for p in root.rglob("*") if p.is_file()}


class Bring(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.main = Path(tmp.name) / "Inkling"
        self.beta = Path(tmp.name) / "Inkling Blood"
        self.stage = Path(tmp.name) / "staged"
        self.index = Path("library/library.json")
        self.old = {"id": "a" * 64, "title": "Older", "added": 10, "format": "Epub", "unknown": 17}
        write(self.main / self.index, {"books": [self.old], "other": ["keep"]})
        write(self.main / "documents/original.md", b"Keep")
        write(self.main / "sync.json", {"device": "main", "documents": {"gone": {"version": 1, "hash": "x"}}})
        self.url = "https://example.test/a"
        self.key = hashlib.sha256(self.url.encode()).hexdigest()
        self.body = Path(f"library/books/{self.key}.json")
        self.marks = Path(f"library/highlights/{self.key}.json")
        self.picture = f"images/{self.key}/1.png"
        self.row = {"id": self.key, "title": "New", "added": 20, "format": "Article", "chapters": 1,
                    "position": {"chapter": 0, "fraction": .625}, "position_at": 25000, "picture": self.picture}
        self.book = {"id": self.key, "title": "New", "format": "Article", "source": {"url": self.url},
                     "chapters": [{"text": f'Words ![image]({self.picture} "Caption")'}]}
        self.highlight = {"chapter": 0, "start": 0, "end": 5, "words": "Words", "made": 30000}
        write(self.beta / self.index, {"books": [self.row]})
        write(self.beta / self.body, self.book)
        write(self.beta / self.marks, {"highlights": [self.highlight], "removed": [{"id": "b" * 64, "at": 456}]})
        write(self.beta / "library" / self.picture, b"\x89PNG bytes")
        write(self.beta / f"library/originals/{self.key}.html", b"<p>Words</p>")
        self.draft = Path("documents/story.md")
        write(self.beta / self.draft, b"\n# Draft\r\nPrivate body")
        os.utime(self.beta / self.draft, (123, 123))

    def test_preview_and_copy_are_additive(self):
        for path in ["sync.json", "settings.json", "sources.json", "reading-activity.json",
                     "conversation.json", f"library/images/{self.key}/asked"]:
            write(self.beta / path, b"left behind")
        write(self.beta / self.index, {"books": [dict(self.row, synced=True)]})
        write(self.beta / "draft.md", b"# Legacy\n")
        write(self.beta / "documents/original.md", b"Keep")
        before = contents(self.main.parent)
        plan = bring.plan(self.main, self.beta)
        self.assertEqual(plan.books, ["New"])
        self.assertCountEqual(plan.drafts, ["Draft", "Legacy"])
        self.assertEqual(contents(self.main.parent), before)
        shutil.copytree(self.main, self.stage)
        plan.apply(self.stage)
        expected = contents(self.main)
        for file in (self.draft, self.body, Path("library") / self.picture, Path(f"library/originals/{self.key}.html")):
            expected[file] = (self.beta / file).read_bytes()
        expected[Path("documents/draft.md")] = b"# Legacy\n"
        actual = contents(self.stage)
        self.assertEqual(json.loads(actual.pop(self.marks)), {"highlights": [self.highlight]})
        self.assertEqual(json.loads(actual.pop(self.index)), {"books": [self.row, self.old], "other": ["keep"]})
        expected.pop(self.index)
        self.assertEqual(actual, expected)
        self.assertEqual((self.stage / self.draft).stat().st_mtime, 123)
        again = bring.plan(self.stage, self.beta)
        self.assertFalse(again.books or again.drafts)
        write(self.stage / self.marks, {"highlights": []})
        with self.assertRaises(ValueError):
            bring.plan(self.stage, self.beta)
        shutil.rmtree(self.stage)
        self.assertEqual(contents(self.main.parent), before)

    def test_missing_beta_or_identical_items_are_noops(self):
        (self.beta / self.marks).unlink()
        for beta in (self.beta.with_name("missing"), self.beta):
            with self.subTest(beta=beta):
                shutil.copytree(self.beta, self.stage)
                before = contents(self.stage)
                plan = bring.plan(self.beta, beta)
                self.assertFalse(plan.books or plan.drafts)
                plan.apply(self.stage)
                self.assertEqual(contents(self.stage), before)
                shutil.rmtree(self.stage)

    def test_original_cover_and_integrity(self):
        original = b"EPUB bytes"
        key = hashlib.sha256(original).hexdigest()
        row = {"id": key, "title": "EPUB", "format": "Epub", "added": 1, "cover": f"{key}.jpg", "chapters": 1}
        write(self.beta / self.index, {"books": [row, self.row]})
        write(self.beta / f"library/books/{key}.json", dict(row, chapters=[{"text": "Chapter"}]))
        write(self.beta / f"library/covers/{key}.jpg", b"\xff\xd8\xffcover")
        file = Path(f"library/originals/{key}.epub")
        write(self.beta / file, original)
        shutil.copytree(self.main, self.stage)
        bring.plan(self.main, self.beta).apply(self.stage)
        self.assertEqual((self.stage / file).read_bytes(), original)
        self.assertEqual((self.stage / f"library/covers/{key}.jpg").read_bytes(), b"\xff\xd8\xffcover")
        write(self.beta / file, b"damaged")
        with self.assertRaises(ValueError):
            bring.plan(self.main, self.beta)

    def test_main_id_collisions_including_unindexed_files_and_pending_deletes(self):
        for path, value in [(self.index, {"books": [self.row]}), (self.body, b"existing"), (self.marks, b"existing"),
                            (Path(f"library/images/{self.key}/icon.png"), b"existing"),
                            (Path(f"library/.removed/{self.key}/item"), b"existing"),
                            (self.draft, b"Other"), (Path("documents/STORY.md"), b"Other")]:
            with self.subTest(path=path):
                shutil.copytree(self.main, self.stage)
                write(self.stage / path, value)
                with self.assertRaises(ValueError):
                    bring.plan(self.stage, self.beta)
                shutil.rmtree(self.stage)
        write(self.beta / "documents/gone.md", b"Pending delete")
        with self.assertRaises(ValueError):
            bring.plan(self.main, self.beta)

    def test_damage_blocks_the_entire_import(self):
        for path, value in [
            (self.index, {"books": [self.row, self.row]}),
            (self.index, {"books": [dict(self.row, picture="../settings.json")]}),
            (self.index, {"books": [dict(self.row, position={"chapter": 1, "fraction": 0})]}),
            (self.index, {"books": [dict(self.row, chapters=True)]}),
            (self.body, dict(self.book, id=self.old["id"])), (self.body, b"{"),
            (self.body, dict(self.book, source={"url": "https://example.test/another"})),
            (self.body, dict(self.book, chapters=[{"text": "\udc00"}])),
            (self.body, dict(self.book, chapters=[{"text": "x" * 2_000_000}])),
            (self.body, dict(self.book, chapters=[])), (self.body, dict(self.book, chapters=[{"text": 1}])),
            (self.body, dict(self.book, chapters=[{"text": f"![alt](images/{self.key}/2.jpg)"}])),
            (self.marks, {"highlights": [{}]}), (self.marks, b"not JSON"), (self.draft, b"Title\n\xff"),
            (self.draft, b"x" * 2_000_000),
            (Path("library") / self.picture, b""), (self.body, None), (self.index, None),
        ]:
            with self.subTest(path=path, value=str(value)[:120]):
                shutil.copytree(self.beta, self.stage)
                if value is None:
                    (self.stage / path).unlink()
                else:
                    write(self.stage / path, value)
                with self.assertRaises(ValueError):
                    bring.plan(self.main, self.stage)
                shutil.rmtree(self.stage)

    def test_copy_verifies_the_item_that_was_previewed(self):
        plan = bring.plan(self.main, self.beta)
        shutil.copytree(self.main, self.stage)
        write(self.beta / self.draft, b"Changed")
        with self.assertRaises(ValueError):
            plan.apply(self.stage)
        self.assertEqual((self.stage / self.index).read_bytes(), (self.main / self.index).read_bytes())


if __name__ == "__main__":
    unittest.main()
