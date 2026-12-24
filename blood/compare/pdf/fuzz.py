"""Seeded mutation fuzzer for PDF, EPUB, and HTML importers.

Runs Blood and Rust workers in isolated subprocesses with memory limits
(RLIMIT_AS <= 4 GiB on Linux) and per-input timeouts, mutating real fixtures
via byte flips, cuts, cross-fixture splices, and swapped objects/chunks.

Usage:
  python3 blood/compare/pdf/fuzz.py --format epub --count 20000 --seed 1342 --fixtures /tmp/inkling-cmp/epubs
  python3 blood/compare/pdf/fuzz.py --format html --count 20000 --seed 117 --fixtures /tmp/inkling-cmp
  python3 blood/compare/pdf/fuzz.py --format pdf-linux --count 20000 --seed 2616 --fixtures /tmp/inkling-pdf-seeds
  python3 blood/compare/pdf/fuzz.py --format pdf --count 20000 --seed 2616 --fixtures /tmp/inkling-pdf-seeds

Legacy mode (no arguments, run inside blood/compare/pdf with tmp/pdf.dylib):
  Replays the original 100,000-case CoreGraphics dylib mutation loop (seed 2616).
"""

from __future__ import annotations

import argparse
import collections
import concurrent.futures
import hashlib
import json
import os
import platform
import random
import re
import resource
import select
import signal
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
IS_MAC = platform.system() == "Darwin"
DEFAULT_BLOOD_BIN = REPO_ROOT / "blood/compare/importing/target/blood_worker"
DEFAULT_RUST_BIN = REPO_ROOT / "blood/compare/importing/target/cargo/release/rust_worker"
MEM_LIMIT_BYTES = 4 * 1024 * 1024 * 1024  # 4 GiB cap


# ---------------------------------------------------------------------------
# Subprocess worker with memory cap and per-request timeout
# ---------------------------------------------------------------------------

class CappedWorker:
    def __init__(self, cmd: list[str], mem_limit: int = MEM_LIMIT_BYTES):
        self.cmd = cmd
        self.mem_limit = mem_limit
        self.proc: subprocess.Popen | None = None
        self.start()

    def _preexec(self):
        os.setsid()
        if not IS_MAC and self.mem_limit > 0:
            try:
                resource.setrlimit(resource.RLIMIT_AS, (self.mem_limit, self.mem_limit))
            except (ValueError, OSError):
                pass

    def start(self):
        self.close()
        self.proc = subprocess.Popen(
            self.cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            bufsize=0,
            preexec_fn=self._preexec,
        )

    def close(self):
        if self.proc is not None:
            try:
                os.killpg(self.proc.pid, signal.SIGKILL)
            except OSError:
                pass
            try:
                self.proc.wait(timeout=1)
            except Exception:
                pass
            self.proc = None

    def call(self, req: dict, timeout: float = 3.0) -> tuple[str, dict | None]:
        """Send one JSONL request and return (status, parsed_json).
        status is one of: 'ok', 'err', 'timeout', 'crash(<rc>)'."""
        if self.proc is None or self.proc.poll() is not None:
            self.start()
        assert self.proc is not None and self.proc.stdin is not None and self.proc.stdout is not None
        line = (json.dumps(req, separators=(",", ":")) + "\n").encode()
        try:
            self.proc.stdin.write(line)
            self.proc.stdin.flush()
        except OSError:
            rc = self.proc.poll()
            self.start()
            return (f"crash({rc})", None)

        fd = self.proc.stdout.fileno()
        buf = bytearray()
        deadline = time.monotonic() + timeout
        while True:
            rem = deadline - time.monotonic()
            if rem <= 0:
                self.start()
                return ("timeout", None)
            rlist, _, _ = select.select([fd], [], [], min(rem, 0.25))
            if not rlist:
                if self.proc.poll() is not None:
                    rc = self.proc.returncode
                    self.start()
                    return (f"crash({rc})", None)
                continue
            chunk = os.read(fd, 65536)
            if not chunk:
                rc = self.proc.wait(timeout=1) if self.proc.poll() is None else self.proc.returncode
                self.start()
                return (f"crash({rc})", None)
            buf.extend(chunk)
            nl = buf.find(b"\n")
            if nl != -1:
                raw = bytes(buf[:nl]).decode("utf-8", errors="replace").strip()
                try:
                    obj = json.loads(raw)
                except json.JSONDecodeError:
                    self.start()
                    return ("crash(bad_json)", None)
                return ("ok" if obj.get("ok") is True else "err", obj)


# ---------------------------------------------------------------------------
# Fixture loading & format-aware mutations
# ---------------------------------------------------------------------------

def load_fixtures(fmt: str, fixtures_dir: Path) -> list[tuple[str, bytes]]:
    items: list[tuple[str, bytes]] = []
    if fmt == "epub":
        for p in sorted(fixtures_dir.rglob("*.epub")):
            sz = p.stat().st_size
            if 100 <= sz <= 250_000:
                items.append((p.name, p.read_bytes()))
    elif fmt == "html":
        for p in sorted(fixtures_dir.rglob("*.html")):
            sz = p.stat().st_size
            if 50 <= sz <= 200_000:
                items.append((str(p.relative_to(fixtures_dir)), p.read_bytes()))
        # Also sample demo HTMLs if directory is sparse
        if len(items) < 20:
            for p in sorted((REPO_ROOT / "apple/Demo").glob("*.html")):
                items.append((p.name, p.read_bytes()))
    elif fmt in ("pdf", "pdf-linux"):
        for p in sorted(fixtures_dir.rglob("*.pdf")):
            sz = p.stat().st_size
            if 50 <= sz <= 100_000:
                items.append((p.name, p.read_bytes()))
    if not items:
        raise RuntimeError(f"No suitable fixtures found for {fmt} under {fixtures_dir}")
    return items


def generate_default_pdf_seeds(out: Path) -> None:
    """Generate a diverse set of valid <100 KB PDF fixtures using only Python stdlib."""
    import base64, zlib
    out.mkdir(parents=True, exist_ok=True)

    def build(objs: list[bytes], root: int = 1, info: int | None = None) -> bytes:
        buf = bytearray(b"%PDF-1.5\n%\xbb\xad\xc0\xde\n")
        offs = [0]
        for idx, body in enumerate(objs, start=1):
            offs.append(len(buf))
            buf += f"{idx} 0 obj\n".encode() + body + b"\nendobj\n"
        xref = len(buf)
        buf += f"xref\n0 {len(objs)+1}\n0000000000 65535 f \n".encode()
        for off in offs[1:]:
            buf += f"{off:010d} 00000 n \n".encode()
        tr = f"<</Size {len(objs)+1}/Root {root} 0 R" + (f"/Info {info} 0 R" if info else "") + ">>"
        buf += f"trailer\n{tr}\nstartxref\n{xref}\n%%EOF\n".encode()
        return bytes(buf)

    # 1. Simple multi-page text PDFs (1, 3, 12 pages)
    for n_pages in (1, 3, 12):
        objs: list[bytes] = [
            b"<</Type/Catalog/Pages 2 0 R>>",
            b"",
            b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
            b"<</Font<</F1 3 0 R>>>>",
            f"<</Title(Seed {n_pages}p)/Author(Fuzzer)>>".encode(),
        ]
        kids = []
        for p in range(n_pages):
            ops = [b"BT /F1 11 Tf 14 TL 72 760 Td"]
            for l in range(15):
                ops.append(f"[(Page {p+1} line {l+1}: ) -80 (The quick brown fox jumps over the lazy dog.)] TJ T*".encode())
            ops.append(b"ET")
            comp = zlib.compress(b"\n".join(ops))
            c = len(objs) + 1
            objs.append(f"<</Filter/FlateDecode/Length {len(comp)}>>\nstream\n".encode() + comp + b"\nendstream")
            pg = len(objs) + 1
            objs.append(f"<</Type/Page/Parent 2 0 R/Contents {c} 0 R>>".encode())
            kids.append(f"{pg} 0 R")
        objs[1] = f"<</Type/Pages/Kids[{' '.join(kids)}]/Count {n_pages}/Resources 4 0 R/MediaBox[0 0 612 792]>>".encode()
        (out / f"seed_text_{n_pages}p.pdf").write_bytes(build(objs, 1, 5))

    # 2. Type0 / ToUnicode CMap + /W range PDF
    cmap = zlib.compress(
        b"/CIDInit /ProcSet findresource begin 12 dict begin begincmap\n"
        b"/CIDSystemInfo <</Registry(Adobe)/Ordering(UCS)/Supplement 0>> def\n"
        b"/CMapName /SeedCMap def /CMapType 2 def\n"
        b"1 begincodespacerange <0000> <ffff> endcodespacerange\n"
        b"2 beginbfrange <0020> <007e> <0020> <00a0> <00ff> <00a0> endbfrange\n"
        b"1 beginbfchar <0001> <D83DDE00> endbfchar\n"
        b"endcmap CMapName currentdict /CMap defineresource pop end end"
    )
    hex_line = "<" + "".join(f"{ord(c):04x}" for c in "Hello CMap world with Unicode ranges and kerning.") + ">"
    c_ops = zlib.compress(f"BT /F1 12 Tf 14 TL 72 720 Td ({hex_line}) Tj {hex_line} Tj ET".encode())
    (out / "seed_cmap.pdf").write_bytes(build([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[6 0 R]/Count 1/MediaBox[0 0 612 792]>>",
        f"<</Filter/FlateDecode/Length {len(cmap)}>>\nstream\n".encode() + cmap + b"\nendstream",
        b"<</Type/Font/Subtype/CIDFontType2/BaseFont/SeedCID/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/FontDescriptor<</Type/FontDescriptor/FontName/SeedCID>>/DW 500/W[0 127 500 128 [600 700]]>>",
        b"<</Type/Font/Subtype/Type0/BaseFont/SeedCID/Encoding/Identity-H/DescendantFonts[4 0 R]/ToUnicode 3 0 R>>",
        b"<</Type/Page/Parent 2 0 R/Resources<</Font<</F1 5 0 R>>>>/Contents 7 0 R>>",
        f"<</Filter/FlateDecode/Length {len(c_ops)}>>\nstream\n".encode() + c_ops + b"\nendstream",
    ]))

    # 3. Form XObject + Outlines + Named Dests PDF
    ops = b"BT /F1 12 Tf 72 720 Td (Outer page text before form.) Tj ET /Fm1 Do"
    fm = b"BT /F1 12 Tf 72 680 Td (Inside form xobject text.) Tj ET"
    (out / "seed_form_outline.pdf").write_bytes(build([
        b"<</Type/Catalog/Pages 2 0 R/Outlines 7 0 R/Names<</Dests<</Names[(sec1) [3 0 R /Fit]]>>>>>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 4 0 R>>/XObject<</Fm1 6 0 R>>>>/Contents 5 0 R>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding<</Type/Encoding/BaseEncoding/WinAnsiEncoding/Differences[65 /Euro /alpha]>>>>",
        f"<</Length {len(ops)}>>\nstream\n".encode() + ops + b"\nendstream",
        f"<</Type/XObject/Subtype/Form/BBox[0 0 612 792]/Length {len(fm)}>>\nstream\n".encode() + fm + b"\nendstream",
        b"<</Type/Outlines/First 8 0 R/Last 8 0 R>>",
        b"<</Title(Section One)/Parent 7 0 R/Dest(sec1)>>",
    ]))

    # 4. ASCII85 + Type1 Differences + array /Contents PDF
    raw1 = b"BT /F1 12 Tf 72 720 Td (First stream part in array contents. ) Tj ET"
    raw2 = b"BT /F1 12 Tf 72 700 Td (Second stream part encoded with ASCII85.) Tj ET"
    a85 = base64.a85encode(raw2) + b"~>"
    (out / "seed_array_a85.pdf").write_bytes(build([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 4 0 R>>>>/Contents[5 0 R 6 0 R]>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/Times-Roman>>",
        f"<</Length {len(raw1)}>>\nstream\n".encode() + raw1 + b"\nendstream",
        f"<</Filter/ASCII85Decode/Length {len(a85)}>>\nstream\n".encode() + a85 + b"\nendstream",
    ]))


PDF_TOKENS = [
    b"99999999", b"-99999999", b"0 0 R", b"1 0 R", b"2 0 R",
    b"(", b")", b"<<", b">>", b"[", b"]", b"\x00", b"NaN", b"1e309",
    b"/Length 999999999", b"/Filter/FlateDecode", b"/Do", b"BT ", b" ET",
    b"begincmap", b"beginbfrange", b"begincidrange", b"endobj",
]
EPUB_TOKENS = [
    b"PK\x03\x04", b"PK\x01\x02", b"PK\x05\x06", b"../", b"/etc/passwd",
    b"<!ENTITY ", b"<![CDATA[", b"<?xml ", b"&amp;", b"&#x10ffff;",
    b"\xff\xff\xff\xff", b"\x00\x00\x00\x00", b"</a>", b"<img src=",
]
HTML_TOKENS = [
    b"<div>", b"</div>", b"<p>", b"</p>", b"<script>", b"</script>",
    b"<!--", b"-->", b"<!DOCTYPE ", b"<table", b"<svg>", b"<math>",
    b"<template>", b"<a>", b"</a>", b"&amp;", b"&#99999999;", b"\x00",
    b"<style>", b"</style>", b"$R[0]=$R[0];",
]

PDF_OBJ_RE = re.compile(rb"\d+\s+\d+\s+obj\b.*?endobj", re.S)
HTML_TAG_RE = re.compile(rb"<[^>]{1,120}>")


def mutate(fmt: str, rng: random.Random, corpus: list[tuple[str, bytes]]) -> tuple[str, bytes]:
    name, orig = rng.choice(corpus)
    b = bytearray(orig)
    tokens = PDF_TOKENS if fmt.startswith("pdf") else (EPUB_TOKENS if fmt == "epub" else HTML_TOKENS)
    ops = 1 + rng.randrange(6)
    for _ in range(ops):
        if not b:
            break
        k = rng.randrange(12)
        if k == 0:
            # Cut (delete slice)
            j = rng.randrange(len(b))
            cut = 1 + rng.randrange(min(max(2, len(b) // 8), 2048))
            del b[j:j + cut]
        elif k == 1:
            # Truncate tail
            j = rng.randrange(max(1, len(b)))
            del b[j:]
        elif k == 2:
            # Splice random bytes
            j = rng.randrange(len(b))
            b[j:j] = rng.randbytes(1 + rng.randrange(64))
        elif k == 3:
            # Cross-fixture splice (take chunk from another fixture)
            _, other = rng.choice(corpus)
            if len(other) >= 16:
                s0 = rng.randrange(len(other))
                slen = 1 + rng.randrange(min(512, len(other) - s0))
                j = rng.randrange(len(b))
                b[j:j] = other[s0:s0 + slen]
        elif k == 4:
            # Insert format-specific hostile token
            j = rng.randrange(len(b))
            tok = rng.choice(tokens)
            b[j:j + 1] = tok
        elif k == 5:
            # Swap two structural objects / chunks
            if fmt.startswith("pdf"):
                objs = list(PDF_OBJ_RE.finditer(b))
                if len(objs) >= 2:
                    m1, m2 = rng.sample(objs, 2)
                    if m1.start() > m2.start():
                        m1, m2 = m2, m1
                    s1, e1 = m1.span()
                    s2, e2 = m2.span()
                    b[s1:e2] = b[s2:e2] + b[e1:s2] + b[s1:e1]
                    continue
            elif fmt == "html":
                tags = list(HTML_TAG_RE.finditer(b))
                if len(tags) >= 2:
                    m1, m2 = rng.sample(tags, 2)
                    if m1.start() > m2.start():
                        m1, m2 = m2, m1
                    s1, e1 = m1.span()
                    s2, e2 = m2.span()
                    b[s1:e2] = b[s2:e2] + b[e1:s2] + b[s1:e1]
                    continue
            # Fallback: swap two byte ranges (works on ZIP headers/entries too)
            if len(b) >= 64:
                sz = 4 + rng.randrange(min(128, len(b) // 4))
                p1 = rng.randrange(len(b) - sz)
                p2 = rng.randrange(len(b) - sz)
                if abs(p1 - p2) >= sz:
                    b[p1:p1 + sz], b[p2:p2 + sz] = b[p2:p2 + sz], b[p1:p1 + sz]
        elif k == 6 and fmt == "epub" and len(b) > 64:
            # Mutate inside a single ZIP entry and repack, so XML/OPF/HTML inside EPUB gets fuzzed too
            try:
                with tempfile.SpooledTemporaryFile(max_size=512_000) as src_f:
                    src_f.write(b)
                    src_f.seek(0)
                    with zipfile.ZipFile(src_f, "r") as zin:
                        infos = zin.infolist()
                        if infos:
                            pick = rng.choice(infos)
                            with tempfile.SpooledTemporaryFile(max_size=512_000) as dst_f:
                                with zipfile.ZipFile(dst_f, "w") as zout:
                                    for info in infos:
                                        data = bytearray(zin.read(info.filename))
                                        if info.filename == pick.filename and data:
                                            for _ in range(1 + rng.randrange(4)):
                                                pos = rng.randrange(len(data))
                                                act = rng.randrange(3)
                                                if act == 0:
                                                    data[pos] ^= 1 << rng.randrange(8)
                                                elif act == 1:
                                                    del data[pos:pos + 1 + rng.randrange(min(64, len(data) - pos))]
                                                else:
                                                    data[pos:pos] = rng.choice(EPUB_TOKENS)
                                        zout.writestr(info, bytes(data))
                                dst_f.seek(0)
                                b = bytearray(dst_f.read())
                                continue
            except Exception:
                pass
            j = rng.randrange(len(b))
            b[j] ^= 1 << rng.randrange(8)
        else:
            # Bit flip
            j = rng.randrange(len(b))
            b[j] ^= 1 << rng.randrange(8)
        # Keep mutated inputs bounded to 600 KiB
        if len(b) > 600_000:
            del b[600_000:]
    return name, bytes(b)


# ---------------------------------------------------------------------------
# Shard runner
# ---------------------------------------------------------------------------

def run_shard(
    shard_id: int,
    fmt: str,
    count: int,
    seed: int,
    corpus: list[tuple[str, bytes]],
    blood_bin: Path | None,
    rust_bin: Path | None,
    timeout: float,
) -> dict:
    rng = random.Random(seed + shard_id * 1_000_003)
    ext = "epub" if fmt == "epub" else ("html" if fmt == "html" else "pdf")
    blood_op = {
        "epub": "parse_epub",
        "html": "parse_article",
        "pdf": "parse_pdf",
        "pdf-linux": "fuzz_pdf_pure",
    }[fmt]
    rust_op = {
        "epub": "parse_epub",
        "html": "parse_article",
        "pdf": "parse_pdf",
        "pdf-linux": "parse_pdf",
    }[fmt]
    path_key = "html_path" if fmt == "html" else "file_path"

    blood_w = CappedWorker([str(blood_bin)]) if blood_bin else None
    rust_w = CappedWorker([str(rust_bin)]) if rust_bin else None

    stats = collections.Counter()
    samples: dict[str, list[dict]] = collections.defaultdict(list)
    seen: set[bytes] = set()

    with tempfile.TemporaryDirectory(prefix=f"inkling-fuzz-{fmt}-s{shard_id}-", dir="/tmp") as td:
        tmp_file = Path(td) / f"case.{ext}"
        done = 0
        attempts = 0
        while done < count and attempts < count * 5:
            attempts += 1
            src_name, data = mutate(fmt, rng, corpus)
            digest = hashlib.blake2b(data, digest_size=12).digest()
            if digest in seen:
                continue
            seen.add(digest)
            done += 1

            tmp_file.write_bytes(data)

            b_st, b_obj = ("skip", None)
            if blood_w is not None:
                req = {"op": blood_op, path_key: str(tmp_file)}
                if fmt == "html":
                    req["url"] = "https://example.com/article"
                b_st, b_obj = blood_w.call(req, timeout=timeout)
                stats[f"blood:{b_st}"] += 1

            r_st, r_obj = ("skip", None)
            if rust_w is not None:
                req = {"op": rust_op, path_key: str(tmp_file)}
                if fmt == "html":
                    req["url"] = "https://example.com/article"
                r_st, r_obj = rust_w.call(req, timeout=timeout)
                stats[f"rust:{r_st}"] += 1

            if b_st.startswith("crash") or b_st == "timeout":
                key = f"blood_{b_st}"
                if len(samples[key]) < 5:
                    samples[key].append({"shard": shard_id, "case": done, "src": src_name, "len": len(data)})
            if r_st.startswith("crash") or r_st == "timeout":
                key = f"rust_{r_st}"
                if len(samples[key]) < 5:
                    samples[key].append({"shard": shard_id, "case": done, "src": src_name, "len": len(data)})

            if fmt != "pdf-linux" and blood_w is not None and rust_w is not None:
                if r_st == "ok" and b_st == "err":
                    stats["diff:rust_ok_blood_err"] += 1
                    err = (b_obj or {}).get("error", "")[:80]
                    stats[f"diff_reason:rust_ok_blood_err:{err}"] += 1
                    if len(samples["rust_ok_blood_err"]) < 5:
                        samples["rust_ok_blood_err"].append({"shard": shard_id, "case": done, "src": src_name, "blood_err": err})
                elif r_st == "err" and b_st == "ok":
                    stats["diff:blood_ok_rust_err"] += 1
                    err = (r_obj or {}).get("error", "")[:80]
                    stats[f"diff_reason:blood_ok_rust_err:{err}"] += 1
                    if len(samples["blood_ok_rust_err"]) < 5:
                        samples["blood_ok_rust_err"].append({"shard": shard_id, "case": done, "src": src_name, "rust_err": err})
                elif r_st == "ok" and b_st == "ok":
                    stats["agree:both_ok"] += 1
                elif r_st == "err" and b_st == "err":
                    stats["agree:both_err"] += 1

            if (done % 5000) == 0:
                print(f"  [shard {shard_id}] {done}/{count}", flush=True)

    if blood_w is not None:
        blood_w.close()
    if rust_w is not None:
        rust_w.close()
    return {"done": done, "stats": dict(stats), "samples": dict(samples)}


def legacy_dylib_fuzz():
    """Original CoreGraphics dylib mutation loop (seed 2616, 100,000 cases)."""
    from compare import run  # type: ignore

    r = random.Random(2616)
    files = [p.read_bytes() for p in sorted(Path("tmp").glob("*.pdf")) if p.stat().st_size < 100000]
    counts = collections.Counter()
    seen = set()
    while len(seen) < 100000:
        original = r.choice(files)
        b = bytearray(original)
        for _ in range(1 + r.randrange(6)):
            if not b:
                break
            j = r.randrange(len(b))
            k = r.randrange(8)
            if k == 0:
                del b[j : j + 1 + r.randrange(80)]
            elif k == 1:
                b[j:j] = r.randbytes(1 + r.randrange(32))
            elif k == 2:
                b[j : j + 1] = r.choice([b"99999999", b"0 0 R", b"(", b">>", b"\x00"])
            else:
                b[j] ^= 1 << r.randrange(8)
        digest = hashlib.sha256(b).digest()
        if digest in seen or b == original:
            continue
        seen.add(digest)
        i = len(seen) - 1
        signal.alarm(3)
        a = run(bytes(b))
        signal.alarm(0)
        counts[a if isinstance(a, str) else "readable"] += 1
        if (i + 1) % 1000 == 0:
            print(i + 1, counts, flush=True)


def main():
    if len(sys.argv) == 1 and Path("tmp/pdf.dylib").is_file():
        legacy_dylib_fuzz()
        return

    ap = argparse.ArgumentParser(description="Seeded subprocess mutation fuzzer for Inkling importers.")
    ap.add_argument("--format", choices=["epub", "html", "pdf", "pdf-linux"], required=True)
    ap.add_argument("--count", type=int, default=20000)
    ap.add_argument("--seed", type=int, default=None)
    ap.add_argument("--fixtures", type=Path, required=True)
    ap.add_argument("--gen-pdf-seeds", action="store_true", help="Populate fixtures dir with built-in stdlib PDF seeds before fuzzing")
    ap.add_argument("--blood-bin", type=Path, default=DEFAULT_BLOOD_BIN)
    ap.add_argument("--rust-bin", type=Path, default=DEFAULT_RUST_BIN)
    ap.add_argument("--no-rust", action="store_true")
    ap.add_argument("--no-blood", action="store_true")
    ap.add_argument("--workers", type=int, default=2, help="Parallel shards (each spawns 1 Blood + 1 Rust worker; 2 shards = 4 processes max)")
    ap.add_argument("--timeout", type=float, default=3.0)
    args = ap.parse_args()

    default_seeds = {"pdf": 2616, "pdf-linux": 2616, "epub": 1342, "html": 117}
    seed = args.seed if args.seed is not None else default_seeds[args.format]
    blood_bin = None if args.no_blood else args.blood_bin.resolve()
    rust_bin = None if args.no_rust else args.rust_bin.resolve()

    # Cap total concurrent subprocesses at 4
    procs_per_shard = (1 if blood_bin else 0) + (1 if rust_bin else 0)
    max_shards = max(1, 4 // max(1, procs_per_shard))
    workers = min(max(1, args.workers), max_shards)

    if args.gen_pdf_seeds:
        generate_default_pdf_seeds(args.fixtures)
    corpus = load_fixtures(args.format, args.fixtures)
    t0 = time.monotonic()
    print(
        f"[fuzz] format={args.format} count={args.count} seed={seed} "
        f"fixtures={len(corpus)} shards={workers} timeout={args.timeout}s",
        flush=True,
    )

    per_shard = [args.count // workers + (1 if i < args.count % workers else 0) for i in range(workers)]
    totals = collections.Counter()
    all_samples: dict[str, list[dict]] = collections.defaultdict(list)
    total_done = 0

    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
        futs = [
            ex.submit(run_shard, i, args.format, per_shard[i], seed, corpus, blood_bin, rust_bin, args.timeout)
            for i in range(workers)
        ]
        for fut in concurrent.futures.as_completed(futs):
            res = fut.result()
            total_done += res["done"]
            for k, v in res["stats"].items():
                totals[k] += v
            for k, v in res["samples"].items():
                if len(all_samples[k]) < 5:
                    all_samples[k].extend(v[: 5 - len(all_samples[k])])

    elapsed = time.monotonic() - t0
    print(f"[fuzz] DONE format={args.format} cases={total_done} elapsed={elapsed:.1f}s ({total_done / max(elapsed, 0.01):.0f} cases/s)")
    for k in sorted(totals):
        if not k.startswith("diff_reason:"):
            print(f"  {k}: {totals[k]}")
    reasons = [(v, k) for k, v in totals.items() if k.startswith("diff_reason:")]
    if reasons:
        print("  Top outcome differences:")
        for v, k in sorted(reasons, reverse=True)[:15]:
            print(f"    {v:6d}  {k[len('diff_reason:'):]}")
    if all_samples:
        print("  Samples:")
        for k, v in sorted(all_samples.items()):
            print(f"    {k}: {v[:3]}")

    blood_bad = sum(v for k, v in totals.items() if k.startswith("blood:crash") or k == "blood:timeout")
    if blood_bad > 0:
        print(f"FAIL: Blood had {blood_bad} crashes/timeouts!", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
