"""Moves made-up data folders between the original app and the Blood one, and compares both."""
import hashlib, json, math, os, random, shutil, struct, subprocess, sys, tempfile, time, zipfile
from pathlib import Path

out, fixtures, demo = map(Path, sys.argv[1:4])
RUST, SWIFT, BLOOD = out / "target/release/migrate-data", out / "original-swift", out / "blood"
problems, checks = [], {}
LIBRARY = "write restore delete migrate document provider model density settings look file page finish insert record position synced archive inbox opened mark join read remove undo turn".split()

TEXT = ["", " ", "Plain", "Ünïcödé — “quotes” ’", "日本語のタイトル", "a\"b\\c/d", "tab\there", "line\nbreak", "\u2028sep\u2029", "👩‍👩‍👧‍👦 family", "e\u0301 vs \u00e9",
        "\u0001\u001f\u007f", "עברית", "<&>'", "\ufeffbom", "${x} $y", "x" * 3000, "İstanbul ß"]


def f32(x): return struct.unpack("f", struct.pack("f", x))[0]


def short(x):
    """The shortest decimal that reads back as the f32, as each app writes it."""
    for n in range(1, 10):
        s = float(f"{x:.{n}g}")
        if f32(s) == x: return s


def plain(v):
    """Without byte order marks: Swift's own decoder drops one that begins a string, so the original never kept it."""
    return json.loads(json.dumps(v, ensure_ascii=False).replace("\ufeff", ""))


class Maker:
    def __init__(self, seed):
        self.r = random.Random(seed)

    def text(self): return self.r.choice(TEXT) if self.r.random() < .5 else " ".join(self.r.choice(TEXT[2:]) for _ in range(3))
    def maybe(self, v): return v if self.r.random() < .6 else None
    def fraction(self): return short(f32(self.r.choice([0, 1, .5, 1 / 3, 1e-7, .98, self.r.random(), self.r.random()])))
    def stamp(self): return self.r.choice([0, 1, 1_760_000_000, self.r.randrange(1_600_000_000, 1_790_000_000)])
    def date(self): return self.r.choice([0.0, 788886123.4567891, -5.25, self.r.uniform(6e8, 8.2e8), self.r.uniform(6e8, 8.2e8)])
    def hex(self): return hashlib.sha256(str(self.r.random()).encode()).hexdigest()
    def place(self, chapters): return {"chapter": self.r.randrange(max(1, chapters)), "fraction": self.fraction()}

    def look(self):
        r = self.r
        return {"mode": r.choice(["light", "dark", "custom", "paper", "sepia", "sage", "dusk", "night"]),
                "custom": {k: "#%06X" % r.randrange(1 << 24) for k in ["background", "foreground", "text", "accent"]},
                "face": r.choice(["Source Serif 4", "Charter", "Georgia", "Iowan Old Style", "Palatino", "Avenir Next"]),
                "text_size": r.choice([15, 32, 21, 19]), "line_spacing": r.choice([120, 220, 175]), "page_width": r.choice([480, 960, 701]),
                "markdown": r.random() < .5, "maths": r.random() < .5}

    def book(self, id=None):
        r, form = self.r, self.r.choice(["Epub", "Pdf", "Article"])
        b = {"id": id or self.hex(), "title": self.text(), "author": self.maybe(self.text()), "format": form, "parser": r.choice([1, 2, 3, 3, 4]),
             "chapters": [{"title": self.maybe(self.text()), "text": f"# Part {i}\n\n{self.text()} words ![p](images/x/{i}.png \"c\")"} for i in range(r.choice([0, 1, 1, 3, 9]))]}
        if form == "Article":
            b["source"] = {"url": r.choice(["https://www.example.com/a?b=c#d", "https://coast.example/newsletters/9", "http://user@Host.example:80/x", "not a url"]),
                           "site": self.maybe(self.text()), "published": self.maybe("2026-10-01T10:00:00+02:00"), "excerpt": self.maybe(self.text())}
        return b

    def entry(self, b):
        r, n = self.r, len(b["chapters"])
        e = {"id": b["id"], "title": b["title"], "author": b["author"], "format": b["format"], "position": self.place(n), "added": self.stamp(), "chapters": n,
             "cover": self.maybe(b["id"] + ".jpg"), "opened": self.stamp(), "position_at": self.stamp() * 1000 + 7, "archived": self.stamp(), "site": self.maybe(self.text()),
             "words": r.choice([0, 12, 10**9]), "excerpt": self.maybe(self.text()), "picture": self.maybe(f"images/{b['id']}/1.png"), "icon": self.maybe(f"images/{b['id']}/icon.png"),
             "inbox": r.random() < .5, "newsletter": r.random() < .3}
        if r.random() < .4: e["moved"] = [{"chapter": r.randrange(3), "from": self.fraction(), "to": self.fraction()} for _ in range(3)]
        return e

    def mark(self, chapters):
        start = self.r.randrange(4000)
        return {"chapter": self.r.randrange(max(1, chapters)), "start": start, "end": start + 1 + self.r.randrange(90), "words": self.text(), "made": self.stamp() * 1000 + self.r.randrange(999)}

    def page(self, pages, pictures):
        name = self.r.choice(pages)
        return {"op": "page", "url": f"https://{self.r.choice(['coast', 'www.shore'])}.example/{name.stem}/{self.r.randrange(3)}", "path": str(name), "pictures": str(pictures)}

    def draft(self): return self.r.choice(["draft", "1767000000000", "quiet-desk", "Zürich notes", "a.b", "📝"]) if self.r.random() < .6 else f"d{self.r.randrange(30)}"

    def writing(self): return self.r.choice(["", "\n\n  \r\n# Title ##\r\nBody\r\n", "###\n\nx", "no newline", "# " + self.text() + "\n\n" + self.text() + str(self.r.random())])

    def edits(self, shelf, n):
        """Everyday use of what `shelf` (a dump) holds."""
        r, ops = self.r, []
        have = {d["id"] for d in shelf["documents"]}
        books = {b["entry"]["id"]: b for b in shelf["books"]}
        for _ in range(n):
            kind = r.choice("write write restore delete document provider model density look look position position position synced archive inbox opened mark mark mark join undo turn".split())
            op = {"op": kind}
            if kind == "write":
                op |= {"id": self.draft(), "text": self.writing() + str(r.random())}; have.add(op["id"])
            elif kind == "restore":
                op |= {"id": self.draft(), "text": self.writing(), "ms": self.stamp() * 1000 + r.randrange(1000)}; have.add(op["id"])
            elif kind in ("delete", "document"): op["id"] = r.choice(sorted(have) + ["gone"])
            elif kind == "provider": op["value"] = r.choice(["Claude", "Gemini", "ChatGpt"])
            elif kind == "model": op |= {"provider": r.choice(["Claude", "Gemini", "ChatGpt"]), "value": r.choice(["", "claude-opus-5-6", "a \"b\" ü"])}
            elif kind == "density": op["value"] = r.choice(["compact", "comfortable"])
            elif kind == "look":
                field, value = r.choice([(k, v) for k, v in self.look().items() if k in ("mode", "face", "text_size", "line_spacing")])
                op |= {"view": r.choice(["reading", "writing"]), "field": field, "value": value}
            elif kind == "turn":
                op["turn"] = {"asked": self.text(), "context": self.text(), "answer": self.text(), "edit": r.random() < .5, "made": self.stamp(), "citations": [
                    {"n": i + 1, "item": self.hex(), "title": self.text(), "place": self.text(), "chapter": r.randrange(9), "start": r.randrange(2**40), "end": 2**53 + 1, "words": self.text()} for i in range(r.randrange(3))]}
            elif not books: continue
            else:
                id = r.choice(sorted(books)); b = books[id]; op["id"] = id; n_ch = b["entry"]["chapters"]
                if kind == "position" and not n_ch: continue  # Nothing to read, so neither app opens it.
                if kind == "position": op["position"] = self.place(n_ch)
                elif kind == "synced": op |= {"position": self.place(n_ch), "chapters": n_ch, "at": r.choice([1, 1_790_000_000_123])}
                elif kind in ("archive", "inbox"): op["on"] = r.random() < .5
                elif kind == "mark": op |= {"new": [self.mark(n_ch) for _ in range(r.randrange(3))], "gone": r.sample(b["marks"]["highlights"], min(1, len(b["marks"]["highlights"])))}
                elif kind == "join": op["marks"] = {"highlights": [self.mark(n_ch)], "removed": [{"id": self.hex(), "at": self.stamp()}]}
            ops.append(op)
        return ops

    # What the Swift side of the app keeps.
    def connection(self, kind, i):
        r = self.r
        c = {"id": f"{kind}-{i}" if kind in ("rss", "substack", "lessWrong") else kind, "name": self.text(), "kind": kind, "address": self.maybe("https://coast.example/feed?a=b&c=%20"), "destination": r.choice(["automatic", "inbox", "library"]),
             "automatic": r.random() < .5, "sendProgress": r.random() < .5, "since": self.maybe(self.date()), "marksSince": self.maybe(self.date()),
             "documents": self.maybe({"cursor": self.text(), "started": self.date()}), "highlights": self.maybe({"cursor": "v1:abc==", "started": self.date()}),
             "retryReaderIDs": self.maybe([f"01k{i}{self.text()}" for i in range(r.randrange(4))]), "lastCheck": self.maybe(self.date()), "problem": self.maybe(self.text()), "lastAdded": r.choice([0, 3, 2**40])}
        return {k: v for k, v in c.items() if v is not None}

    def source_mark(self):
        m = {"id": f"m{self.r.randrange(40)}", "text": self.text(), "note": self.maybe(self.text()), "made": self.maybe(self.date())}
        return {k: v for k, v in m.items() if v is not None}

    def catalog(self):
        r = self.r
        drop = lambda d: {k: v for k, v in d.items() if v is not None}
        ids = [self.hex() for _ in range(6)]
        kinds = ["readwise", "notion", "raindrop", "bookmarks", "rss", "substack", "lessWrong", "files", "share", "newsletters", "feeds"]
        return {"connections": [self.connection(k, i) for i, k in enumerate(kinds) if r.random() < .7], "destinations": {i: r.choice(["automatic", "inbox", "library"]) for i in ids}, "channels": {i: r.choice(["feed", "newsletter"]) for i in ids[:3]},
                "references": {self.hex(): drop({"connection": r.choice(kinds), "itemID": i, "readerID": self.maybe("01kabc"), "progress": self.fraction(), "tags": [self.text() for _ in range(r.randrange(3))], "added": self.maybe(r.random() < .5)}) for i in ids},
                "notebooks": {i: drop({"id": i, "title": self.text(), "author": self.maybe(self.text()), "url": self.maybe(r.choice(["https://coast.example/%E2%9C%93?q=a%20b#c", "mailto:a@b.example", "relative/path"])), "collection": self.maybe(self.text()), "marks": [self.source_mark() for _ in range(r.randrange(4))]}) for i in ids[:4]},
                "defaults": {k: r.choice(["automatic", "inbox", "library"]) for k in kinds if r.random() < .5}}

    def design(self): return {k: self.r.choice([-100, 100, 0, 60, self.r.randrange(-100, 101)]) for k in ("warmth", "brightness", "character")}
    def voice(self): return self.r.choice(["system", "inkling", "af_heart", "am_michael", "af_bella", "af_sarah", "am_fenrir"])

    def voices(self):
        r = self.r
        part = lambda: {"narrator": {}} if r.random() < .3 else {"voice": {"_0": self.voice()}}
        return {"designs": {self.voice(): self.design() for _ in range(3)}, "presets": {self.text(): {"voice": self.voice(), "design": self.design()} for _ in range(3)}, "readings": {f"Term{i} ü": "Keeva" for i in range(3)},
                "casts": {self.hex(): {"enabled": r.random() < .5, "parts": {f"name {i}": part() for i in range(3)}, "leads": ["finn", "jane eyre"][:r.randrange(3)], "aliases": {"eyre": "jane eyre"} if r.random() < .5 else {}} for _ in range(3)}}

    def state(self, kept, n):
        r, ops = self.r, []
        connections = [c["id"] for c in kept["sources"]["connections"]] or ["files"]
        books = [a["bookID"] for a in kept["audio"]] + ["book-é", "b2"]
        items = ["item-1", "item \"2\"", self.hex()]
        casts = list(kept["voices"]["casts"]) + ["new-book"]
        for _ in range(n):
            kind = r.choice("connect default configure import import import read-time read-time finished design preset unpreset say part cast record-audio record-audio pause discard".split())
            op = {"op": kind}
            if kind == "connect": op |= {"kind": r.choice(["rss", "substack", "lessWrong", "readwise"]), "name": self.text(), "address": self.maybe("https://a.example/f")}
            elif kind == "default": op |= {"kind": r.choice(["share", "files", "rss"]), "destination": r.choice(["automatic", "inbox", "library"])}
            elif kind == "configure": op |= {"id": r.choice(connections), "destination": r.choice(["automatic", "inbox", "library"]), "automatic": r.random() < .5, "progress": r.random() < .5}
            elif kind == "import":
                op |= {"id": r.choice(connections), "item": r.choice(items), "added": r.random() < .5, "at": self.fraction(), "entry": {k: v for k, v in {
                    "id": f"e{r.randrange(5)}", "title": self.text(), "url": self.maybe("https://coast.example/a?b=%20c"), "format": r.choice(["article", "pdf", "epub", "highlights"]), "channel": self.maybe("newsletter"), "author": self.maybe(self.text()),
                    "collection": self.maybe(self.text()), "tags": [self.text()], "progress": self.maybe(self.fraction()), "highlights": [self.source_mark() for _ in range(r.randrange(3))]}.items() if v is not None}}
            elif kind in ("read-time", "finished"):
                op |= {"item": r.choice(items), "zone": r.choice(["America/New_York", "Asia/Kathmandu", "UTC", "Pacific/Apia"]), "date": r.choice([1_793_509_260.5, 1_772_953_200.25, 1_760_000_000 + r.randrange(10**7) + .125])}
                if kind == "read-time": op["ms"] = r.choice([1, 61_337, 119_999, 500_000])
            elif kind == "design": op |= {"voice": self.voice(), "design": self.design()}
            elif kind == "preset": op |= {"name": "Late  night", "narrator": {"voice": self.voice(), "design": self.design()}}
            elif kind == "unpreset": op["name"] = "Late night"
            elif kind == "say": op |= {"was": r.choice([None, "Term0 ü"]), "term": r.choice(["TERM1 Ü", " O’Brien  jr ", "New"]), "sound": " Oh  Brian "}
            elif kind == "part": op |= {"book": r.choice(casts), "name": r.choice(["finn", "name 1", "Ünal"]), "voice": r.choice(["narrator", self.voice()])}
            elif kind == "cast": op |= {"book": r.choice(casts), "on": r.random() < .5}
            else:
                op["book"] = r.choice(books)
                if kind == "record-audio": op |= {"fingerprint": r.choice(["f1", "f2"]), "chapters": 3, "chapter": r.randrange(4), "offset": r.randrange(9000), "fraction": r.random(), "key": r.choice(["", "k1", "k2 ü"])}
            ops.append({k: v for k, v in op.items() if v is not None})
        return ops


def run(who, folder, ops):
    if not ops: return ""
    with tempfile.NamedTemporaryFile("w", suffix=".ops", dir=work, delete=False) as f:
        f.write("\n".join(json.dumps(o, ensure_ascii=False).replace("\u2028", "\\u2028") for o in ops))
    said = subprocess.run([who, "run", folder, f.name], capture_output=True, text=True, timeout=300)
    if said.returncode: raise SystemExit(f"{who} died: {said.stderr[-2000:]} {f.name}")
    os.unlink(f.name)
    return said.stdout


def original(folder, ops):
    """In order, with the Swift stores and the Rust ones each doing their own."""
    return run(RUST, folder, [o for o in ops if o["op"] in LIBRARY]) + run(SWIFT, folder, [o for o in ops if o["op"] not in LIBRARY])


def say(who, folder):
    said = subprocess.run([who, "dump", folder], capture_output=True, text=True, timeout=300)
    if said.returncode: raise SystemExit(f"{who} dump failed: {said.stderr[-2000:]}")
    try: return json.loads(said.stdout)
    except ValueError: raise SystemExit(f"{who} dump of {folder}: {said.returncode} {said.stdout[:300]} {said.stderr[-2000:]}")


def dump(who, folder):
    """From a copy, since opening prepared audio tidies its folder."""
    with tempfile.TemporaryDirectory(dir=work) as t:
        spare = Path(t) / "data"
        copy(folder, spare)
        result = say(BLOOD, spare) if who == "blood" else say(RUST, spare) | say(SWIFT, spare)
        for key in ("sources", "reading", "voices"):
            if not isinstance(result[key], dict): problems.append(f"{who} cannot open {key} in {folder.name}")
        for key, ids in (("documents", [d["id"] for d in result["documents"]]), ("books", [b["entry"]["id"] for b in result["books"]])):
            if len(set(ids)) != len(ids): problems.append(f"{who} has duplicate {key} in {folder.name}")
        return result


def settle(v, since, key=""):
    """Times made during this run differ between two runs. Sets have no order."""
    if isinstance(v, dict): return {k: settle(x, since, k) for k, x in v.items()}
    if isinstance(v, list):
        v = [settle(x, since, key) for x in v]
        return sorted(v) if key in ("retryReaderIDs", "finished") else v
    if key in ("added", "opened", "archived", "position_at", "at", "changed", "requested", "made") and isinstance(v, (int, float)):
        # Each book opened is a second later than the last, however fast they are opened.
        for unit in (1, 1e3, 1e9):
            if since * unit - unit <= v <= (time.time() + 600) * unit: return "now"
        if key == "requested" and v >= since - 978307200 - 1: return "now"
    if key == "run": return "run"
    return v


def differ(a, b, at=""):
    if isinstance(a, dict) and isinstance(b, dict):
        return [d for k in sorted(a.keys() | b.keys()) for d in (differ(a[k], b[k], f"{at}.{k}") if k in a and k in b else [f"{at}.{k}: {'only in ' + ('second' if k in b else 'first')}"])]
    if isinstance(a, list) and isinstance(b, list) and len(a) == len(b): return [d for i in range(len(a)) for d in differ(a[i], b[i], f"{at}[{i}]")]
    # A place is an f32 however many digits it is printed with; a time keeps its microsecond.
    if type(a) in (int, float) and type(b) in (int, float) and float in (type(a), type(b)) and (f32(a) == f32(b) if at.endswith(("fraction", "progress", ".from", ".to")) else abs(a - b) < 1e-6): return []
    return [] if a == b and isinstance(a, bool) == isinstance(b, bool) else [f"{at}: {str(a)[:120]!r} | {str(b)[:120]!r}"]


def leaves(v): return sum(map(leaves, v.values() if isinstance(v, dict) else v)) if isinstance(v, (dict, list)) else 1


def same(what, a, b, since):
    checks[what] = checks.get(what, 0) + leaves(a)
    found = differ(settle(a, since), settle(b, since))
    for d in found[:12]: problems.append(f"{what}: {d}")
    if len(found) > 12: problems.append(f"{what}: and {len(found) - 12} more")


def copy(a, b): shutil.copytree(a, b, symlinks=True, copy_function=shutil.copy2)


def files(folder):
    return {str(p.relative_to(folder)): (p.read_bytes(), p.stat().st_mtime_ns) for p in sorted(Path(folder).rglob("*")) if p.is_file()}


def untouched(what, before, after, theirs=({}, {})):
    """Nothing the original left alone, given its folder before and `after` the same use, is changed, touched, dropped or added."""
    for name in sorted(before.keys() | after.keys()):
        if before.get(name) == after.get(name): checks[what] = checks.get(what, 0) + 1; continue
        if theirs[0].get(name) != theirs[1].get(name):
            if (name in after) != (name in theirs[1]):
                problems.append(f"{what}: only one app kept {name}")
            elif name in after and not name.endswith(".json") and after[name][0] != theirs[1][name][0]:
                problems.append(f"{what}: {name} differs in bytes")
            continue
        if name == "documents/d1.tmp": continue  # The original's own name for a half-written d1, so a write of d1 takes it.
        kind = "gone" if name not in after else "new" if name not in before else "changed" if before[name][0] != after[name][0] else "touched"
        problems.append(f"{what}: {name} is {kind}")


def epub(source, to, comment):
    shutil.copy(source, to)
    with zipfile.ZipFile(to, "a") as z: z.comment = comment


def make(folder, m, pages, pictures, files_in):
    r = m.r
    drafts = [{"op": "restore", "id": i, "text": m.writing(), "ms": m.stamp() * 1000 + r.randrange(1000)} for i in ("draft", "1767000000000", "Zürich notes", "a.b", "📝")]
    drafts += [{"op": "write", "id": f"d{i}", "text": m.writing()} for i in range(r.randrange(30))]
    settings = {"provider": r.choice(["Claude", "Gemini", "ChatGpt"]), "models": {k: r.choice(["", "own model", "ü\"\\"]) for k in ("Claude", "Gemini", "ChatGpt") if r.random() < .5}, "appearance": m.look(),
                "reading": {"look": m.look(), "synced": r.random() < .5, "pages": r.choice(["scroll", "paged"]), "density": r.choice(["compact", "comfortable"])}, "document": r.choice(["draft", "gone", "📝"])}
    ops = drafts + [{"op": "settings", "value": settings}] + [{"op": "file", "path": str(p)} for p in files_in] + [m.page(pages, pictures) for _ in range(4)]
    for _ in range(6):
        b = m.book(); ops.append({"op": "insert", "book": b})
        b = m.book(); ops.append({"op": "record", "book": b, "entry": m.entry(b)})
    failed = original(folder, ops)
    shelf = say(RUST, folder)
    ops = m.edits(shelf, 60)
    gone = r.choice(shelf["books"])["entry"]["id"]
    ops = [o for o in ops if o.get("id") != gone or o["op"] in ("mark", "position")] + [{"op": "remove", "id": gone}]
    failed += original(folder, ops + [{"op": "catalog", "value": plain(m.catalog())}, {"op": "voices", "value": plain(m.voices())}])
    failed += original(folder, plain(m.state(say(SWIFT, folder), 60)))
    if failed: problems.append(f"making a folder: {failed[:600]}")
    # What else a folder gathers.
    for name, data in {"draft.tmp": b"half", "documents/d1.tmp": b"half a dr", "documents/.hidden.md": b"# hidden", "documents/notes.txt": b"mine", "documents/bad.md": b"# caf\xe9", "documents/sub/inner.md": b"x",
                       "library/stray.json": b"{", "library/books/orphan.json": b"{}", "library/.library.json.1.2.tmp": b"{", "profile-photo.jpg": (pictures / "photo.jpg").read_bytes(), "fake-server.json": b'{"later":1}',
                       "sync.json": json.dumps({"device": "mac-12345678", "documents": {"draft": {"version": 3, "hash": m.hex()}, "📝": {"version": 2**53 + 1, "hash": "x"}}}).encode(), "later-version.json": b"[1.0]"}.items():
        (folder / name).parent.mkdir(parents=True, exist_ok=True)
        (folder / name).write_bytes(data)
    shelf = say(RUST, folder)
    for b in shelf["books"][:3]:
        asked = folder / f"library/images/{b['entry']['id']}/asked"
        asked.parent.mkdir(parents=True, exist_ok=True); asked.write_bytes(b"")
    for i, ns in enumerate([0, 1, 4_070_908_800_123_456_789, 1_760_000_000_999_999_999]):
        p = folder / f"documents/t{i}.md"; p.write_text(f"t{i}"); os.utime(p, ns=(ns, ns))
    old = 1_700_000_000_123_456_789
    for p in folder.rglob("*"):
        if p.is_file() and p.parent.name != "documents": os.utime(p, ns=(old, old))


def damage(folder):
    with tempfile.TemporaryDirectory(dir=work) as t:
        damaged = Path(t) / "damaged"
        copy(folder, damaged)
        for name in ("sources.json", "reading-activity.json", "InklingVoices/preferences/narration.json", "library/library.json"):
            (damaged / name).write_bytes(b'{"unfinished":')
        before = files(damaged)
        attempts = [{"op": "default", "kind": "share", "destination": "library"},
                    {"op": "finished", "item": "book", "zone": "UTC", "date": 1_760_000_000},
                    {"op": "cast", "book": "book", "on": True}]
        for driver in (SWIFT, BLOOD, SWIFT):
            for op in attempts:
                if not run(driver, damaged, [op]).startswith("failed"):
                    problems.append(f"{driver} accepted {op['op']} on a damaged store")
            if driver == BLOOD and not run(driver, damaged, [{"op": "insert", "book": Maker(0).book()}]).startswith("failed"):
                problems.append("Blood accepted an insert on a damaged index")
            untouched("damaged stores after rejected edits", before, files(damaged))


def legacy():
    with tempfile.TemporaryDirectory(dir=work) as t:
        folder = Path(t)
        original(folder, [{"op": "write", "id": "draft", "text": "current"}])
        (folder / "draft.md").write_text("older")
        for driver in (BLOOD, RUST, BLOOD):
            if run(driver, folder, [{"op": "migrate"}]): problems.append(f"{driver} failed to migrate")
            texts = sorted(d["text"] for d in say(driver, folder)["documents"])
            same("legacy draft collision", ["current", "older"], texts, time.time())
        if (folder / "draft.md").exists(): problems.append("legacy draft left behind")


def swap(seed, pages, pictures, books):
    m, since = Maker(seed), time.time()
    a = work / f"{seed}"; a.mkdir()
    make(a, m, pages, pictures, books)
    say(SWIFT, a)  # Opening deletes prepared audio that can't be resumed, in both apps.
    before = files(a)
    first = dump("original", a)
    if seed == int(sys.argv[5]): damage(a)
    # Opened by Blood, read only.
    opened = work / f"{seed}-open"; copy(a, opened)
    seen = say(BLOOD, opened)
    same("Blood reads the original's folder", first, seen, since)
    untouched("files after Blood reads", before, files(opened))
    # Used by Blood, against the same use by the original.
    by_blood, by_original, control = work / f"{seed}-blood", work / f"{seed}-original", work / f"{seed}-control"
    copy(a, by_blood); copy(a, by_original); copy(a, control)
    since = time.time()
    for turn in range(3):
        ops = m.edits(first, 40) + plain(m.state(first, 40)) + [m.page(pages, pictures), {"op": "file", "path": str(m.r.choice(books))}]
        m.r.shuffle(ops)
        was, was_original, was_control = files(by_blood), files(by_original), files(control)
        hands = [("blood", by_blood), ("original", by_original)]
        # The second time each folder changes hands, as when the writer goes back.
        if turn == 1: hands = [("original", by_blood), ("blood", by_original)]
        said = [original(f, ops) if who == "original" else run(BLOOD, f, [o for o in ops if o["op"] in LIBRARY] + [o for o in ops if o["op"] not in LIBRARY]) for who, f in hands]
        said.append(original(control, ops))
        if any(said): problems.append(f"seed {seed} use {turn}: {[s[:400] for s in said]}")
        first = dump("original", control)
        same(f"reverse handoff after use {turn + 1}", first, dump("original", by_original), since)
        same(f"the original reads use {turn + 1}", first, dump("original", by_blood), since)
        same(f"Blood reads use {turn + 1}", first, dump("blood", by_blood), since)
        reference = was_control, files(control)
        untouched(f"files after use {turn + 1}", was, files(by_blood), reference)
        untouched(f"reverse files after use {turn + 1}", was_original, files(by_original), reference)
    for p in (a, opened, by_blood, by_original, control): shutil.rmtree(p)


work = Path(tempfile.mkdtemp(prefix="inkling-migrate-"))
try:
    os.environ["INKLING_DATA_DIR"] = str(work / "data")
    if fixtures == Path("generated"):
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "importing"))
        from bench_limits import gen_epub, gen_text_pdf
        fixtures = work
        gen_epub(work / "walden.epub", num_chapters=4)
        gen_text_pdf(work / "rfc2616.pdf", num_pages=3)
    pictures = work / "pictures"; pictures.mkdir()
    shutil.copy(demo / "pictures/haywain.jpg", pictures / "photo.jpg")
    shutil.copy(demo / "pictures/wikisource-icon.png", pictures / "icon.png")
    pages = []
    for i, (head, body) in enumerate([
        ('<meta property="og:site_name" content="Shore &amp; Söhne"><link rel="icon" href="/icon.png"><meta property="og:image" content="/photo.jpg">', "The tide rose steadily over the coastal flats while birds lifted. "),
        ("", 'A <em>quiet</em> page with a <a href="https://a.example/x">link</a> and <img src="/photo.jpg" alt="A cart"> 日本語 text. '),
        ('<link rel="icon" href="/icon.png">', "Plain words here, and more of them. "),
    ]):
        page = work / f"page{i}.html"
        page.write_text(f"<!doctype html><html><head><title>Page {i} ü</title>{head}</head><body><article><h1>Page {i} ü</h1>" + f"<p>{body * 12}</p>" * 4 + "</article></body></html>")
        pages.append(page)
    books = [fixtures / "rfc2616.pdf"]
    for i in range(3):
        epub(fixtures / "walden.epub", work / f"walden{i}.epub", b"copy %d" % i); books.append(work / f"walden{i}.epub")
    legacy()
    for seed in range(int(sys.argv[5]), int(sys.argv[5]) + int(sys.argv[4])):
        swap(seed, pages, pictures, books)
        if len(problems) > 40: break
finally:
    if not os.environ.get("KEEP"): shutil.rmtree(work, ignore_errors=True)
for name, n in checks.items(): print(f"{name}: {n} values")
print("\n".join(problems) or "no differences")
sys.exit(bool(problems))
