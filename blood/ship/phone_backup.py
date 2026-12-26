"""Inventory an offline Xcode container export. Never contact a phone or read Keychain."""

import argparse
import hashlib
from pathlib import Path
import plistlib

import bring


def files(folder):
    for entry in sorted(folder.iterdir()):
        bring.require(not entry.is_symlink(), "Link in export")
        if entry.is_dir():
            yield from files(entry)
        else:
            bring.require(entry.is_file(), "Special file in export")
            yield entry


def inventory(export):
    bring.require(export.suffix == ".xcappdata" and not export.is_symlink(), "Expected Xcode export")
    digest = hashlib.sha256()
    for path in files(export):
        name = path.relative_to(export).as_posix().encode()
        digest.update(name + b"\0" + bring.digest(path))

    library = export / "AppData/Library"
    root = library / "Application Support/Inkling"
    bring.require(root.is_dir() and not (root / "draft.md").exists(), "Missing library or legacy draft")
    prefs = library / "Preferences/com.tobygodat.inkling.dev.plist"
    bring.require(isinstance(plistlib.loads(prefs.read_bytes()), dict), "Missing Dev preferences")
    books = bring.index(root)["books"]
    ids = {book["id"] for book in books}
    for folder in ["books", "highlights"]:
        bring.require(all(path.stem in ids for path in (root / "library" / folder).glob("*.json")),
                      "Unindexed book or marks")
    marks = 0
    for book in books:
        bring.book_files(root, book)
        path = root / "library/highlights" / (book["id"] + ".json")
        if path.exists():
            marks += len(bring.read(path)["highlights"])
    drafts = {}
    for path in bring.drafts(root).values():
        path.read_bytes().decode()
        drafts[path.stem] = bring.digest(path).hex()
    bring.require(books or drafts, "Empty library")
    for name in ["settings", "conversation", "sources", "reading-activity"]:
        path = root / (name + ".json")
        if path.exists():
            bring.read(path)
    sync = root / "sync.json"
    bases = bring.read(sync)["documents"] if sync.exists() else {}
    bring.require(isinstance(bases, dict), "Missing draft bases")
    for base in bases.values():
        bring.require(isinstance(base, dict) and bring.whole(base["version"])
                      and bring.BOOK_ID.fullmatch(base["hash"]), "Invalid draft base")
    changed = sum(bases.get(key, {}).get("hash") != value for key, value in drafts.items())
    return (len(books), marks, len(drafts), changed, len(bases.keys() - drafts.keys())), digest.hexdigest()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", type=Path)
    parser.add_argument("--expect", help="SHA-256 from the first check")
    args = parser.parse_args()
    try:
        (books, marks, drafts, changed, absent), checksum = inventory(args.export)
    except Exception:
        parser.exit(1, "Stop: incomplete, unsafe or unsupported Dev export. Keep the original and inspect locally.\n")
    if args.expect is not None and args.expect != checksum:
        parser.exit(1, "Stop: export contents changed.\n")
    print(f"Books and articles: {books}. Active highlights: {marks}. Drafts: {drafts}.")
    print(f"Compared with local sync receipts: {changed} new or changed drafts, {absent} absent.")
    print("Export SHA-256:", checksum)
    print("This checks a copy, not restorability, Keychain, the App Group or server state.")
