"""Add local items to a private, verified copy of the shipping data folder."""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import tempfile


INDEX = Path("library/library.json")
BOOK_ID = re.compile("[0-9a-f]{64}")
IMAGE = re.compile(r"(?:(?:[0-9]+|lead|icon)\.(?:jpg|png|gif|webp)|icon\.ico)")
ORIGINAL = {"Article": "html", "Epub": "epub", "Pdf": "pdf"}
MAX_FILE = 25 * 1024 * 1024
MAX_READ = 64 * 1024 * 1024
MAX_ROW_TEXT = 2_000_000 - 1024
ENTRY_FIELDS = set("id title author format position added chapters cover opened position_at archived site words "
                   "excerpt picture icon inbox newsletter moved".split())


def require(ok, message="Invalid or damaged beta item."):
    if not ok:
        raise ValueError(message)


def digest(source):
    if isinstance(source, bytes):
        return hashlib.sha256(source).digest()
    h = hashlib.sha256()
    with source.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.digest()


def unique(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), "Duplicate field in library data.")
    return obj


def read(path, limit=MAX_READ):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size <= limit,
            "Missing, unsafe or oversized library file.")
    obj = json.loads(path.read_bytes().decode(), object_pairs_hook=unique)
    require(isinstance(obj, dict), "Invalid library file.")
    encode(obj)
    return obj


def encode(obj):
    return json.dumps(obj, ensure_ascii=False, allow_nan=False, indent=2).encode()


def whole(value):
    return type(value) is int and 0 <= value < 2**64


def fraction(value):
    return type(value) in (float, int) and 0 <= value <= 1


def strings(obj, *fields):
    return all(obj.get(k) is None or isinstance(obj[k], str) for k in fields)


def index(root):
    path = root / INDEX
    if not path.exists():
        require(not any((root / "library/books").glob("*.json")), "Books without a library index.")
        return {"books": []}
    data = read(path)
    require(isinstance(data.get("books"), list), "Invalid library index.")
    seen = set()
    for e in data["books"]:
        require(isinstance(e, dict) and isinstance(e.get("id"), str) and e["id"] and e["id"] not in seen
                and e["id"] not in (".", "..") and "/" not in e["id"] and "\0" not in e["id"]
                and isinstance(e.get("title"), str) and e.get("format") in ("Epub", "Pdf", "Article")
                and whole(e.get("added")), "Invalid or repeated library entry.")
        seen.add(e["id"])
        require(strings(e, "author", "cover", "site", "excerpt", "picture", "icon")
                and all(whole(e.get(k, 0)) for k in ("chapters", "opened", "position_at", "archived", "words"))
                and all(isinstance(e.get(k, False), bool) for k in ("inbox", "newsletter")), "Invalid library entry.")
        if "position" in e:
            p = e["position"]
            require(isinstance(p, dict) and whole(p.get("chapter")) and fraction(p.get("fraction")),
                    "Invalid reading position.")
        require(isinstance(e.get("moved", []), list))
        for m in e.get("moved", []):
            require(isinstance(m, dict) and whole(m.get("chapter")) and fraction(m.get("from"))
                    and fraction(m.get("to")) and fraction(m.get("start", 0)) and fraction(m.get("end", 1)))
    return data


def highlights(path):
    marks = read(path)
    require(isinstance(marks.get("highlights"), list) and isinstance(marks.get("removed", []), list))
    active = []
    for h in marks["highlights"]:
        require(isinstance(h, dict) and isinstance(h.get("words"), str) and h["words"]
                and len(h["words"].encode()) <= MAX_ROW_TEXT
                and all(whole(h.get(k)) and h[k] < 2**53 for k in ("chapter", "start", "end", "made"))
                and h["start"] < h["end"], "Invalid beta highlight.")
        active.append({k: h[k] for k in ("chapter", "start", "end", "words", "made")})
    for r in marks.get("removed", []):
        require(isinstance(r, dict) and isinstance(r.get("id"), str) and BOOK_ID.fullmatch(r["id"])
                and whole(r.get("at")), "Invalid beta highlight removal.")
    local = {"highlights": active}
    return path if marks == local else encode(local)


def picture(path):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size <= MAX_FILE, "Missing or unsafe picture.")
    with path.open("rb") as f:
        header = f.read(12)
    magic = {".png": b"\x89PNG", ".jpg": b"\xff\xd8\xff", ".gif": b"GIF8", ".ico": b"\0\0\1\0", ".webp": b"RIFF"}
    require(path.suffix in magic and header.startswith(magic[path.suffix])
            and (path.suffix != ".webp" or header[8:] == b"WEBP"), "Damaged beta picture.")


def book_files(beta, row):
    key = row["id"]
    require(BOOK_ID.fullmatch(key), "Invalid beta book ID.")
    require(row["added"] < 2**53 and row.get("position_at", 0) < 2**53, "Invalid beta timestamp.")
    base = beta / "library"
    body = base / f"books/{key}.json"
    b = read(body, MAX_FILE)
    chapters = b.get("chapters")
    require(b.get("id") == key and b.get("format") == row["format"] and isinstance(b.get("title"), str)
            and strings(b, "author") and whole(b.get("parser", 0)) and b.get("parser", 0) < 2**32
            and isinstance(chapters, list) and chapters and row.get("chapters", len(chapters)) == len(chapters)
            and row.get("position", {}).get("chapter", 0) < len(chapters), "Invalid or mismatched beta book.")
    url = ""
    if b.get("source") is not None:
        source = b["source"]
        require(isinstance(source, dict) and isinstance(source.get("url"), str)
                and strings(source, "site", "published", "excerpt"))
        url = source["url"]
        if row["format"] == "Article":
            canonical = url.strip().split("#", 1)[0]
            require(canonical and hashlib.sha256(canonical.encode()).hexdigest() == key, "Mismatched beta article URL.")
    require(len((row["title"] + (row.get("author") or "") + url).encode()) <= MAX_ROW_TEXT, "Oversized beta book row.")
    files = {body: body}
    original = base / f"originals/{key}.{ORIGINAL[row['format']]}"
    if original.exists():
        require(original.is_file() and not original.is_symlink() and original.stat().st_size > 0
                and (row["format"] == "Article" or digest(original).hex() == key), "Damaged beta original.")
        files[original] = original
    cover = row.get("cover")
    if cover is not None:
        require(re.fullmatch(key + r"\.(jpg|png|gif|webp)", cover), "Invalid beta cover path.")
        path = base / "covers" / cover
        picture(path)
        files[path] = path
    images = base / "images" / key
    if images.exists():
        require(images.is_dir() and not images.is_symlink())
        for path in images.iterdir():
            if IMAGE.fullmatch(path.name):
                picture(path)
                files[path] = path
    refs = [row[k] for k in ("picture", "icon") if row.get(k) is not None]
    for chapter in chapters:
        require(isinstance(chapter, dict) and isinstance(chapter.get("text"), str)
                and strings(chapter, "title") and "blocks" not in chapter, "Invalid beta chapter.")
        require(len(((chapter.get("title") or "") + chapter["text"]).encode()) <= MAX_ROW_TEXT,
                "Beta chapter exceeds the sync size limit.")
        refs.extend(re.findall(r"\]\((images/[^)\s]+)", chapter["text"]))
    for ref in refs:
        require(ref == f"images/{key}/{Path(ref).name}" and base / ref in files, "Missing or unsafe beta image reference.")
    marks = base / f"highlights/{key}.json"
    if marks.exists():
        files[marks] = highlights(marks)
    return {path.relative_to(beta): src for path, src in files.items()}


def drafts(root):
    paths = {}
    for path in sorted((root / "documents").glob("*.md")):
        if not path.name.startswith("."):
            require(path.is_file() and not path.is_symlink() and path.stem.casefold() not in paths,
                    "Invalid or repeated draft ID.")
            paths[path.stem.casefold()] = path
    old = root / "draft.md"
    if old.exists():
        require(old.is_file() and not old.is_symlink() and old.stat().st_size <= MAX_READ, "Invalid legacy draft.")
        text = old.read_bytes().decode()
        if text.strip():
            require("draft" not in paths or paths["draft"].read_bytes().decode() == text, "Legacy draft ID collision.")
            paths.setdefault("draft", old)
    return paths


class Plan:
    def __init__(self):
        self.books = []
        self.drafts = []
        self.files = {}
        self.index = None

    def add(self, rel, source):
        self.files[rel] = (source, digest(source))

    def apply(self, staged):
        for rel, (source, expected) in self.files.items():
            target = staged / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open("xb") as out:
                if isinstance(source, bytes):
                    out.write(source)
                else:
                    with source.open("rb") as src:
                        shutil.copyfileobj(src, out)
            if target.suffix == ".md":
                stamp = source.stat().st_mtime_ns
                os.utime(target, ns=(stamp, stamp))
            require(digest(target) == expected, "Beta copy verification failed.")
        if self.index is not None:
            path = staged / INDEX
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
                f.write(self.index)
            require(Path(f.name).read_bytes() == self.index, "Library index verification failed.")
            os.replace(f.name, path)


def plan(main, beta):
    """Read only. The caller inventories both trees for links and concurrent changes."""
    result = Plan()
    if not beta.exists():
        return result
    data = index(main)
    existing = {row["id"]: row for row in data["books"]}
    occupied = {p.stem.casefold() for p in (main / "library").glob("*/*")}
    occupied.update(key.casefold() for key in existing)
    incoming = index(beta)["books"]
    for row in reversed(incoming):
        key = row["id"]
        files = book_files(beta, row)
        local = {k: v for k, v in row.items() if k in ENTRY_FIELDS}
        if key in existing:
            require(existing[key] in (row, local), "Book ID collision.")
            for rel, source in files.items():
                require((main / rel).is_file(), "Book ID collision.")
                actual = digest(main / rel)
                require(actual == digest(source) or actual == digest(beta / rel), "Book ID collision.")
            continue
        require(key not in occupied, "Book ID collision with existing library files.")
        for rel, source in files.items():
            result.add(rel, source)
        at = next((i for i, e in enumerate(data["books"]) if e["added"] <= row["added"]), len(data["books"]))
        data["books"].insert(at, local)
        result.books.insert(0, row["title"] or "Untitled")
    if result.books:
        result.index = encode(data)
        require(len(result.index) <= MAX_READ, "Combined index exceeds the MCP limit.")
    current = drafts(main)
    sync = main / "sync.json"
    bases = read(sync).get("documents", {}) if sync.exists() else {}
    require(isinstance(bases, dict), "Invalid shipping sync records.")
    known = {key.casefold() for key in bases}
    for key, path in drafts(beta).items():
        require(path.stat().st_size <= MAX_ROW_TEXT, "Beta draft exceeds the sync size limit.")
        text = path.read_bytes().decode()
        if key in current:
            require(path.stem == current[key].stem and text == current[key].read_bytes().decode(), "Draft ID collision.")
            continue
        require(key not in known, "Draft ID collision with a shipping sync record.")
        require(re.fullmatch("[A-Za-z0-9_-]{1,64}", path.stem), "Invalid beta draft ID for sync.")
        line = next((s.strip() for s in text.split("\n") if s.strip()), "")
        result.drafts.append(line.lstrip("#").strip()[:120] or "Untitled")
        result.add(Path("documents") / path.name, path)
    return result
