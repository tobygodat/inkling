#!/usr/bin/env python3
"""Memory benchmark and hostile-file test harness for Inkling Blood vs Rust importers.

Runs each case in an isolated subprocess with a strict memory cap (<= 4 GB on Linux)
and timeout, recording exact peak RSS (ru_maxrss via wait4) and wall-clock time.
Generates large inputs on the fly inside a temporary directory and deletes each
file immediately after testing to keep disk usage minimal.
"""

import json
import os
import resource
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib
from pathlib import Path

IS_MAC = sys.platform == "darwin"
MEM_CAP_BYTES = 4 * 1024 * 1024 * 1024  # 4 GiB max per process


def rss_mib(rusage_maxrss: int) -> float:
    if IS_MAC:
        return rusage_maxrss / (1024.0 * 1024.0)
    return rusage_maxrss / 1024.0


def run_measured(cmd, stdin_bytes=None, timeout_s=90, mem_cap=MEM_CAP_BYTES):
    """Run a subprocess, enforcing memory cap (Linux) and timeout, returning exact child peak RSS.

    On macOS, wraps with `/usr/bin/time -l` and parses `maximum resident set size`.
    On Linux, uses `sh -c 'ulimit -v ...; exec "$@"'` (no preexec_fn -> posix_spawn)
    and reads exact `ru_maxrss` via `os.wait4`.
    """
    if IS_MAC:
        actual_cmd = ["/usr/bin/time", "-l", *cmd]
    elif mem_cap:
        cap_kb = mem_cap // 1024
        actual_cmd = ["/bin/sh", "-c", f'ulimit -v {cap_kb} && exec "$@"', "_", *cmd]
    else:
        actual_cmd = cmd

    t0 = time.monotonic()
    p = subprocess.Popen(
        actual_cmd,
        stdin=subprocess.PIPE if stdin_bytes is not None else subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        start_new_session=True,
    )
    if stdin_bytes is not None:
        try:
            p.stdin.write(stdin_bytes)
            p.stdin.close()
        except BrokenPipeError:
            pass

    timed_out = False
    deadline = t0 + timeout_s
    rusage = None
    status = None
    hwm_kb = 0
    proc_status = f"/proc/{p.pid}/status" if not IS_MAC else None

    def sample_hwm():
        nonlocal hwm_kb
        if proc_status:
            try:
                with open(proc_status, "r") as sf:
                    name = ""
                    val = 0
                    for ln in sf:
                        if ln.startswith("Name:"):
                            name = ln.split(":", 1)[1].strip()
                        elif ln.startswith("VmHWM:"):
                            val = int(ln.split()[1])
                            break
                    # Ignore pre-exec python fork image and sh wrapper
                    if name and name not in ("python3", "python", "sh") and val > hwm_kb:
                        hwm_kb = val
            except OSError:
                pass

    while True:
        sample_hwm()
        pid, st, ru = os.wait4(p.pid, os.WNOHANG)
        if pid == p.pid:
            status = st
            rusage = ru
            break
        if time.monotonic() >= deadline:
            timed_out = True
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                try:
                    p.kill()
                except ProcessLookupError:
                    pass
            _, st, ru = os.wait4(p.pid, 0)
            status = st
            rusage = ru
            break
        time.sleep(0.002)

    elapsed = time.monotonic() - t0
    out = p.stdout.read().decode("utf-8", errors="replace").strip() if p.stdout else ""
    err = p.stderr.read().decode("utf-8", errors="replace").strip() if p.stderr else ""
    if p.stdout:
        p.stdout.close()
    if p.stderr:
        p.stderr.close()

    if os.WIFEXITED(status):
        rc = os.WEXITSTATUS(status)
    elif os.WIFSIGNALED(status):
        rc = -os.WTERMSIG(status)
    else:
        rc = -999

    peak = (hwm_kb / 1024.0) if (not IS_MAC and hwm_kb > 0) else (rss_mib(rusage.ru_maxrss) if rusage else 0.0)
    if IS_MAC and err:
        for line in err.splitlines():
            if "maximum resident set size" in line:
                parts = line.strip().split()
                if parts and parts[0].isdigit():
                    peak = int(parts[0]) / (1024.0 * 1024.0)
                break
    parsed = None
    if out:
        try:
            parsed = json.loads(out.splitlines()[-1])
        except Exception:
            parsed = {"raw": out[:200]}
    return {
        "rc": rc,
        "timed_out": timed_out,
        "elapsed_s": elapsed,
        "peak_mib": peak,
        "result": parsed,
        "stderr": err[:300],
    }


# ---------------------------------------------------------------------------
# Generators for PDFs, EPUBs, Web Pages, and Hostile Files
# ---------------------------------------------------------------------------

def make_png(width: int, height: int, payload: bytes = b"") -> bytes:
    """Create a minimal valid PNG header with declared width x height."""
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    idat = payload if payload else zlib.compress(b"\x00\x00\x00\x00")
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


def make_jpeg(width: int, height: int) -> bytes:
    """Create a minimal JPEG with SOF0 declaring width x height."""
    sof0 = struct.pack(">BHHB", 8, height, width, 3) + b"\x01\x11\x00\x02\x11\x00\x03\x11\x00"
    sof0_seg = b"\xff\xc0" + struct.pack(">H", len(sof0) + 2) + sof0
    return b"\xff\xd8" + sof0_seg + b"\xff\xd9"


def make_gif(width: int, height: int) -> bytes:
    return b"GIF89a" + struct.pack("<HHBBB", width, height, 0, 0, 0) + b"\x3b"


def make_webp_vp8x(width: int, height: int) -> bytes:
    w1 = width - 1
    h1 = height - 1
    vp8x = bytes([0, 0, 0, 0, w1 & 0xFF, (w1 >> 8) & 0xFF, (w1 >> 16) & 0xFF,
                  h1 & 0xFF, (h1 >> 8) & 0xFF, (h1 >> 16) & 0xFF])
    body = b"WEBP" + b"VP8X" + struct.pack("<I", len(vp8x)) + vp8x
    return b"RIFF" + struct.pack("<I", len(body)) + body


def build_pdf_objects(objs: list[bytes], root_num: int = 1, info_num: int | None = None) -> bytes:
    out = bytearray(b"%PDF-1.5\n%\xbb\xad\xc0\xde\n")
    offsets = [0]
    for idx, body in enumerate(objs, start=1):
        offsets.append(len(out))
        out += f"{idx} 0 obj\n".encode() + body + b"\nendobj\n"
    xref_pos = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets[1:]:
        out += f"{off:010d} 00000 n \n".encode()
    trailer = f"<</Size {len(objs) + 1}/Root {root_num} 0 R"
    if info_num is not None:
        trailer += f"/Info {info_num} 0 R"
    trailer += ">>"
    out += f"trailer\n{trailer}\nstartxref\n{xref_pos}\n%%EOF\n".encode()
    return bytes(out)


def gen_text_pdf(path: Path, num_pages: int, lines_per_page: int = 40):
    """Generate a clean multi-page text PDF."""
    objs: list[bytes] = []
    # 1: Catalog, 2: Pages, 3: Font, 4: Resources, 5: Info
    objs.append(b"<</Type/Catalog/Pages 2 0 R>>")
    objs.append(b"")  # placeholder for Pages
    objs.append(b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>")
    objs.append(b"<</Font<</F1 3 0 R>>>>")
    objs.append(f"<</Title(Bench {num_pages} Pages)/Author(Benchmark)>>".encode())

    kids = []
    base_line = "The quick brown fox jumps over the lazy dog while reading a steady line of prose."
    for p in range(num_pages):
        ops = [b"BT /F1 11 Tf 14 TL 72 760 Td"]
        for l in range(lines_per_page):
            ops.append(f"(Page {p+1} line {l+1}: {base_line}) Tj T*".encode())
        ops.append(b"ET")
        stream_data = zlib.compress(b"\n".join(ops))
        c_num = len(objs) + 1
        objs.append(f"<</Filter/FlateDecode/Length {len(stream_data)}>>\nstream\n".encode() + stream_data + b"\nendstream")
        p_num = len(objs) + 1
        objs.append(f"<</Type/Page/Parent 2 0 R/Contents {c_num} 0 R>>".encode())
        kids.append(f"{p_num} 0 R")

    objs[1] = (
        f"<</Type/Pages/Kids[{' '.join(kids)}]/Count {num_pages}"
        f"/Resources 4 0 R/MediaBox[0 0 612 792]>>"
    ).encode()
    path.write_bytes(build_pdf_objects(objs, root_num=1, info_num=5))


def gen_scanned_pdf(path: Path, num_pages: int = 40, img_bytes_each: int = 1024 * 1024):
    """Generate a scanned PDF full of large image XObjects and no text."""
    objs: list[bytes] = [
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"",  # 2: Pages
    ]
    # Use pseudo-random incompressible bytes so file size is ~40 MB
    rng_block = os.urandom(65536)
    img_payload = rng_block * (img_bytes_each // len(rng_block))
    kids = []
    for p in range(num_pages):
        img_num = len(objs) + 1
        # Fake DCTDecode image stream (never decoded by text extractors)
        objs.append(
            f"<</Type/XObject/Subtype/Image/Width 2000/Height 3000/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Length {len(img_payload)}>>\nstream\n".encode()
            + img_payload
            + b"\nendstream"
        )
        c_ops = b"q 612 0 0 792 0 0 cm /Im0 Do Q"
        c_num = len(objs) + 1
        objs.append(f"<</Length {len(c_ops)}>>\nstream\n".encode() + c_ops + b"\nendstream")
        p_num = len(objs) + 1
        objs.append(
            f"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</XObject<</Im0 {img_num} 0 R>>>>/Contents {c_num} 0 R>>".encode()
        )
        kids.append(f"{p_num} 0 R")
    objs[1] = f"<</Type/Pages/Kids[{' '.join(kids)}]/Count {num_pages}>>".encode()
    path.write_bytes(build_pdf_objects(objs, root_num=1))


def gen_huge_stream_pdf(path: Path, target_mb: int = 16):
    """Generate a 1-page PDF with one huge content stream (~target_mb MB uncompressed)."""
    line = b"(A moderately long sentence inside a single huge PDF content stream for memory testing.) Tj T*\n"
    n_lines = (target_mb * 1024 * 1024) // len(line)
    # Keep extracted text under 8 MB if needed, or fill with graphics ops + text
    # Mix graphics ops (no text output) and real text so text stays ~500 KB while stream is 16 MB
    gfx = b"0 0 m 100 100 l S 0 0 m 200 200 l S 0 0 m 300 300 l S 0 0 m 400 400 l S\n"
    n_gfx = (target_mb * 1024 * 1024) // len(gfx)
    stream_raw = b"BT /F1 11 Tf 14 TL 72 760 Td\n" + (line * 200) + b"ET\n" + (gfx * n_gfx)
    stream_comp = zlib.compress(stream_raw, level=1)
    objs = [
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[5 0 R]/Count 1/Resources<</Font<</F1 3 0 R>>>>/MediaBox[0 0 612 792]>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        f"<</Filter/FlateDecode/Length {len(stream_comp)}>>\nstream\n".encode() + stream_comp + b"\nendstream",
        b"<</Type/Page/Parent 2 0 R/Contents 4 0 R>>",
    ]
    path.write_bytes(build_pdf_objects(objs, root_num=1))


def gen_large_cmap_pdf(path: Path, num_pages: int = 100, num_ranges: int = 64):
    """Generate a PDF whose Type0 font has a huge ToUnicode CMap (65,536 mapped codes) shared across pages."""
    # 64 bfranges of 1024 codes each = 65,536 total mapped entries, plus large /W range
    cmap_lines = [
        b"/CIDInit /ProcSet findresource begin 12 dict begin begincmap",
        b"/CIDSystemInfo <</Registry(Adobe)/Ordering(UCS)/Supplement 0>> def",
        b"/CMapName /HugeCMap def /CMapType 2 def",
        b"1 begincodespacerange <0000> <ffff> endcodespacerange",
        f"{num_ranges} beginbfrange".encode(),
    ]
    step = 65536 // num_ranges
    for r in range(num_ranges):
        lo = r * step
        hi = lo + step - 1
        # Map 0x0020..0x007E cleanly to ASCII, others to valid BMP scalars
        base = 0x0041 if lo > 0x007F else lo
        cmap_lines.append(f"<{lo:04x}> <{hi:04x}> <{base:04x}>".encode())
    cmap_lines.append(b"endbfrange endcmap CMapName currentdict /CMap defineresource pop end end")
    cmap_comp = zlib.compress(b"\n".join(cmap_lines))

    # Build a hex string for ASCII text: "Large CMap test sentence on page ..."
    def hex_utf16(s: str) -> bytes:
        return ("<" + "".join(f"{ord(c):04x}" for c in s) + ">").encode()

    objs = [
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"",  # 2: Pages
        f"<</Filter/FlateDecode/Length {len(cmap_comp)}>>\nstream\n".encode() + cmap_comp + b"\nendstream",  # 3: ToUnicode
        b"<</Type/Font/Subtype/CIDFontType2/BaseFont/HugeFont/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/FontDescriptor<</Type/FontDescriptor/FontName/HugeFont>>/DW 500/W[0 65535 500]>>",  # 4: Descendant
        b"<</Type/Font/Subtype/Type0/BaseFont/HugeFont/Encoding/Identity-H/DescendantFonts[4 0 R]/ToUnicode 3 0 R>>",  # 5: Type0
        b"<</Font<</F1 5 0 R>>>>",  # 6: Resources
    ]
    kids = []
    for p in range(num_pages):
        ops = [b"BT /F1 11 Tf 14 TL 72 760 Td"]
        for l in range(10):
            s = f"Page {p+1} line {l+1}: testing a very large ToUnicode CMap font across pages."
            ops.append(hex_utf16(s) + b" Tj T*")
        ops.append(b"ET")
        c_comp = zlib.compress(b"\n".join(ops))
        c_num = len(objs) + 1
        objs.append(f"<</Filter/FlateDecode/Length {len(c_comp)}>>\nstream\n".encode() + c_comp + b"\nendstream")
        p_num = len(objs) + 1
        objs.append(f"<</Type/Page/Parent 2 0 R/Contents {c_num} 0 R>>".encode())
        kids.append(f"{p_num} 0 R")
    objs[1] = f"<</Type/Pages/Kids[{' '.join(kids)}]/Count {num_pages}/Resources 6 0 R/MediaBox[0 0 612 792]>>".encode()
    path.write_bytes(build_pdf_objects(objs, root_num=1))


def gen_epub(
    path: Path,
    num_chapters: int = 20,
    num_images: int = 0,
    image_size: int = 0,
    paras_per_chapter: int = 10,
    extra_image_bytes: bytes | None = None,
):
    """Generate a valid EPUB3 archive."""
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr("mimetype", "application/epub+zip", compress_type=zipfile.ZIP_STORED)
        zf.writestr(
            "META-INF/container.xml",
            '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
            compress_type=zipfile.ZIP_DEFLATED,
        )
        manifest = ['<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>']
        spine = []
        nav_items = []
        for i in range(num_chapters):
            manifest.append(f'<item id="ch{i}" href="ch{i}.xhtml" media-type="application/xhtml+xml"/>')
            spine.append(f'<itemref idref="ch{i}"/>')
            nav_items.append(f'<li><a href="ch{i}.xhtml">Chapter {i+1}</a></li>')
        for j in range(num_images):
            manifest.append(f'<item id="img{j}" href="img{j}.png" media-type="image/png"/>')

        opf = (
            '<?xml version="1.0" encoding="utf-8"?>'
            '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
            '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
            f'<dc:title>Bench EPUB ({num_chapters}ch, {num_images}img)</dc:title>'
            '<dc:creator>Benchmark</dc:creator></metadata>'
            f'<manifest>{"".join(manifest)}</manifest>'
            f'<spine>{"".join(spine)}</spine></package>'
        )
        zf.writestr("OEBPS/content.opf", opf, compress_type=zipfile.ZIP_DEFLATED)
        nav = (
            '<?xml version="1.0" encoding="utf-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
            f'<body><nav epub:type="toc"><ol>{"".join(nav_items)}</ol></nav></body></html>'
        )
        zf.writestr("OEBPS/nav.xhtml", nav, compress_type=zipfile.ZIP_DEFLATED)

        para = "<p>The tide came in slowly over the flats, and the birds lifted as it reached them. It was never the same twice.</p>\n"
        body_base = para * paras_per_chapter
        for i in range(num_chapters):
            img_tags = ""
            if num_images > 0:
                start_img = (i * num_images) // num_chapters
                end_img = ((i + 1) * num_images) // num_chapters
                img_tags = "".join(f'<p><img src="img{j}.png" alt="Figure {j}"/></p>\n' for j in range(start_img, end_img))
            ch = (
                '<?xml version="1.0" encoding="utf-8"?>'
                '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
                f'<h1>Chapter {i+1}</h1>\n{body_base}{img_tags}</body></html>'
            )
            zf.writestr(f"OEBPS/ch{i}.xhtml", ch, compress_type=zipfile.ZIP_DEFLATED)

        if num_images > 0:
            if extra_image_bytes is not None:
                img_data = extra_image_bytes
            else:
                # Valid PNG header + random incompressible payload of image_size bytes
                raw = os.urandom(max(16, image_size - 64))
                img_data = make_png(16, 16, payload=raw)
            for j in range(num_images):
                # Vary 4 bytes near end so each image is distinct if needed, stored uncompressed
                zf.writestr(f"OEBPS/img{j}.png", img_data, compress_type=zipfile.ZIP_STORED)


def gen_large_html(path: Path, target_mb: int = 25, kind: str = "prose"):
    """Generate a large web page (~target_mb MB)."""
    head = (
        '<!doctype html><html><head><title>Large Web Page Benchmark</title>'
        '<meta name="author" content="Benchmark Author"></head><body><article>'
        '<h1>Large Web Page Benchmark</h1>\n'
    )
    tail = "</article></body></html>\n"
    if kind == "prose":
        chunk = (
            "<p>The tide came in slowly over the flats, and the birds lifted as it reached them. "
            "It is <em>never</em> the same twice, and the light shifts across the water with every passing cloud.</p>\n"
        )
        reps = (target_mb * 1024 * 1024) // len(chunk)
        with open(path, "w", encoding="utf-8") as f:
            f.write(head)
            batch = chunk * 500
            for _ in range(reps // 500):
                f.write(batch)
            f.write(chunk * (reps % 500))
            f.write(tail)
    elif kind == "long_prose":
        # 25 MB readable article with ~25,000 paragraphs (~50k DOM nodes, under MAX_NODES=500k)
        sent = "The tide came in slowly over the flats, and the birds lifted as it reached them across the gray water. "
        chunk = "<p>" + (sent * 10) + "</p>\n"
        reps = (target_mb * 1024 * 1024) // len(chunk)
        with open(path, "w", encoding="utf-8") as f:
            f.write(head)
            batch = chunk * 200
            for _ in range(reps // 200):
                f.write(batch)
            f.write(chunk * (reps % 200))
            f.write(tail)
    else:
        # Realistic 25 MB SPA page: 24 MB inline script/state JSON + normal 5 KB article
        art_para = "<p>The tide came in slowly over the flats, and the birds lifted as it reached them. It is never the same twice.</p>\n"
        script_chunk = ',"item":"abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"'
        reps = ((target_mb - 1) * 1024 * 1024) // len(script_chunk)
        with open(path, "w", encoding="utf-8") as f:
            f.write(head)
            f.write(art_para * 20)
            f.write('<script>window.__DATA__={"a":1')
            batch = script_chunk * 1000
            for _ in range(reps // 1000):
                f.write(batch)
            f.write("};</script>")
            f.write(tail)


# ---------------------------------------------------------------------------
# Hostile File Generators
# ---------------------------------------------------------------------------

def gen_hostile_epubs(tmp: Path) -> list[tuple[str, Path]]:
    cases = []

    # 1. Deflate zip bomb (single entry: 500 MB of zeroes compressed to ~500 KB)
    p = tmp / "zip_bomb_single.epub"
    zeros = b"\x00" * (1024 * 1024)
    comp = zlib.compressobj(9, zlib.DEFLATED, -15)
    # Use zipfile with raw chunks via writestr on 200 MB of zeroes -> ~200 KB zip
    with zipfile.ZipFile(p, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        zf.writestr("content.opf",
            '<package><manifest><item id="c" href="bomb.xhtml" media-type="application/xhtml+xml"/></manifest>'
            '<spine><itemref idref="c"/></spine></package>')
        with zf.open("bomb.xhtml", "w") as out:
            out.write(b"<html><body><p>")
            for _ in range(250):
                out.write(zeros)
            out.write(b"</p></body></html>")
    cases.append(("epub:zip_bomb_250MB", p))

    # 2. Multi-entry zip bomb (30 entries x 10 MB = 300 MB uncompressed, ~300 KB zip)
    p = tmp / "zip_bomb_multi.epub"
    with zipfile.ZipFile(p, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        items = "".join(f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(30))
        refs = "".join(f'<itemref idref="c{i}"/>' for i in range(30))
        zf.writestr("content.opf", f'<package><manifest>{items}</manifest><spine>{refs}</spine></package>')
        big = b"<html><body><p>" + (b"A" * (10 * 1024 * 1024)) + b"</p></body></html>"
        for i in range(30):
            zf.writestr(f"c{i}.xhtml", big)
    cases.append(("epub:zip_bomb_multi_300MB", p))

    # 3. Nested zip (zip inside EPUB)
    p = tmp / "nested_zip.epub"
    inner_buf = tmp / "_inner.zip"
    with zipfile.ZipFile(inner_buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("inner.txt", b"hello" * 10000)
    inner_bytes = inner_buf.read_bytes()
    inner_buf.unlink()
    with zipfile.ZipFile(p, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        zf.writestr("content.opf",
            '<package><manifest><item id="c" href="ch.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="z" href="nested.zip" media-type="application/zip"/></manifest>'
            '<spine><itemref idref="c"/></spine></package>')
        zf.writestr("ch.xhtml", '<html><body><p>Normal text with nested zip present.</p><img src="nested.zip"/></body></html>')
        zf.writestr("nested.zip", inner_bytes)
    cases.append(("epub:nested_zip", p))

    # 4. Path traversal ../ in zip entry
    p = tmp / "path_dotdot.epub"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="../evil.opf"/></rootfiles></container>')
        zf.writestr("../evil.opf", "<package/>")
    cases.append(("epub:path_traversal_dotdot", p))

    # 5. Absolute path /etc/passwd in zip entry
    p = tmp / "path_abs.epub"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="/etc/passwd"/></rootfiles></container>')
        zf.writestr("/etc/passwd", "root:x:0:0::/root:/bin/sh")
    cases.append(("epub:path_absolute", p))

    # 6. Symlink entry in EPUB zip
    p = tmp / "symlink.epub"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>')
        zf.writestr("OEBPS/content.opf",
            '<package><manifest><item id="c" href="ch.xhtml" media-type="application/xhtml+xml"/></manifest>'
            '<spine><itemref idref="c"/></spine></package>')
        zi = zipfile.ZipInfo("OEBPS/ch.xhtml")
        zi.create_system = 3  # Unix
        zi.external_attr = (0o120777 << 16)  # S_IFLNK
        zf.writestr(zi, "/etc/passwd")
    cases.append(("epub:unix_symlink", p))

    # 7. XML entity expansion (Billion Laughs)
    p = tmp / "billion_laughs.epub"
    lol = (
        '<?xml version="1.0"?>'
        '<!DOCTYPE lolz ['
        '<!ENTITY lol "lol">'
        '<!ENTITY lol2 "&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;&lol;">'
        '<!ENTITY lol3 "&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;&lol2;">'
        '<!ENTITY lol4 "&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;&lol3;">'
        '<!ENTITY lol5 "&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;&lol4;">'
        '<!ENTITY lol6 "&lol5;&lol5;&lol5;&lol5;&lol5;&lol5;&lol5;&lol5;&lol5;&lol5;">'
        '<!ENTITY lol7 "&lol6;&lol6;&lol6;&lol6;&lol6;&lol6;&lol6;&lol6;&lol6;&lol6;">'
        '<!ENTITY lol8 "&lol7;&lol7;&lol7;&lol7;&lol7;&lol7;&lol7;&lol7;&lol7;&lol7;">'
        '<!ENTITY lol9 "&lol8;&lol8;&lol8;&lol8;&lol8;&lol8;&lol8;&lol8;&lol8;&lol8;">'
        ']>'
        '<html><body><p>&lol9; Real text after entity.</p></body></html>'
    )
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        zf.writestr("content.opf",
            '<package><manifest><item id="c" href="ch.xhtml" media-type="application/xhtml+xml"/></manifest>'
            '<spine><itemref idref="c"/></spine></package>')
        zf.writestr("ch.xhtml", lol)
    cases.append(("epub:xml_billion_laughs", p))

    # 8. Deeply nested XML (10,000 deep <div> and <blockquote>)
    p = tmp / "deep_xml.epub"
    deep = "<html><body>" + ("<div>" * 10000) + "<p>Deep text here.</p>" + ("</div>" * 10000) + "</body></html>"
    deep_bq = "<html><body>" + ("<blockquote>" * 2000) + "<p>Quoted deep text.</p>" + ("</blockquote>" * 2000) + "</body></html>"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        zf.writestr("content.opf",
            '<package><manifest>'
            '<item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>'
            '</manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>')
        zf.writestr("c1.xhtml", deep)
        zf.writestr("c2.xhtml", deep_bq)
    cases.append(("epub:deep_xml_10000", p))

    # 9. Huge declared length in ZIP header (uncompressed size = 0xFFFFFFFE)
    p = tmp / "huge_declared_len.epub"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
    raw = bytearray(p.read_bytes())
    # Patch uncompressed_size in local header (offset 22) and central dir
    cd_idx = raw.find(b"PK\x01\x02")
    struct.pack_into("<I", raw, 22, 0xFFFFFFFE)
    struct.pack_into("<I", raw, cd_idx + 24, 0xFFFFFFFE)
    p.write_bytes(bytes(raw))
    cases.append(("epub:huge_declared_len", p))

    # 10. Encrypted ZIP
    p = tmp / "encrypted.epub"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml", "hello")
    raw = bytearray(p.read_bytes())
    raw[6] |= 1  # set encrypted flag in local header
    cd_idx = raw.find(b"PK\x01\x02")
    raw[cd_idx + 8] |= 1  # set encrypted flag in central header
    p.write_bytes(bytes(raw))
    cases.append(("epub:encrypted_zip", p))

    # 11. Truncated EPUB
    p = tmp / "truncated.epub"
    gen_epub(p, num_chapters=2)
    b = p.read_bytes()
    p.write_bytes(b[: len(b) // 2])
    cases.append(("epub:truncated", p))

    # 12. Pictures declaring 100,000 x 100,000 pixels (PNG, WebP, GIF, JPEG)
    p = tmp / "pixel_bomb.epub"
    with zipfile.ZipFile(p, "w") as zf:
        zf.writestr("META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        zf.writestr("content.opf",
            '<package><manifest>'
            '<item id="c" href="ch.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="i1" href="bomb.png" media-type="image/png" properties="cover-image"/>'
            '<item id="i2" href="bomb.webp" media-type="image/webp"/>'
            '<item id="i3" href="bomb.gif" media-type="image/gif"/>'
            '<item id="i4" href="bomb.jpg" media-type="image/jpeg"/>'
            '</manifest><spine><itemref idref="c"/></spine></package>')
        zf.writestr("ch.xhtml",
            '<html><body><h1>Pixel Bomb</h1><p>Some readable prose here.</p>'
            '<img src="bomb.png" alt="png bomb"/>'
            '<img src="bomb.webp" alt="webp bomb"/>'
            '<img src="bomb.gif" alt="gif bomb"/>'
            '<img src="bomb.jpg" alt="jpg bomb"/>'
            '</body></html>')
        zf.writestr("bomb.png", make_png(100000, 100000))
        zf.writestr("bomb.webp", make_webp_vp8x(100000, 100000))
        zf.writestr("bomb.gif", make_gif(65535, 65535))
        zf.writestr("bomb.jpg", make_jpeg(65535, 65535))
    cases.append(("epub:pixel_bomb_100k", p))

    return cases


def gen_hostile_htmls(tmp: Path) -> list[tuple[str, Path]]:
    cases = []
    # 1. Deeply nested HTML (10,000 divs)
    p = tmp / "deep_html.html"
    p.write_text("<html><body>" + ("<div>" * 10000) + "<p>Deep HTML prose sentence that is long enough to be readable.</p>" + ("</div>" * 10000) + "</body></html>")
    cases.append(("html:deep_10000_divs", p))

    # 2. Adoption agency bomb (nested formatting tags)
    p = tmp / "adoption_bomb.html"
    p.write_text("<html><body>" + ("<b><i><a><p>" * 500) + "text" + ("</b></i></a></p>" * 500) + "</body></html>")
    cases.append(("html:adoption_bomb", p))

    # 3. XML entity expansion in HTML
    p = tmp / "html_entities.html"
    p.write_text('<!DOCTYPE html [<!ENTITY a "xxxxxxxxxx"><!ENTITY b "&a;&a;&a;&a;&a;">]><html><body><article><p>&b; ' + ("Readable prose. " * 20) + '</p></article></body></html>')
    cases.append(("html:doctype_entities", p))

    # 4. Nested sidenote with footnote-backref (DOM detach corruption test!)
    p = tmp / "nested_sidenote.html"
    p.write_text(
        '<html><body><article><p>' + ("The tide came in slowly over the flats. " * 20)
        + '<span class="sidenote">Outer note <span class="sidenote footnote-backref">Inner backref</span></span>'
        + '</p></article></body></html>'
    )
    cases.append(("html:nested_sidenote_backref", p))

    # 5. Cyclic React streaming move
    p = tmp / "react_cycle.html"
    p.write_text(
        '<html><body><div id="S:0"><template id="B:0"></template><p>text</p></div>'
        '<script>$RC("B:0","S:0");$RS("S:0","B:0");</script></body></html>'
    )
    cases.append(("html:react_stream_cycle", p))

    # 6. Truncated HTML with unclosed tag/attr/comment/script
    p = tmp / "truncated.html"
    p.write_text('<html><body><article><p>Some text here</p><script>var x = "unclosed<!-- <script ')
    cases.append(("html:truncated", p))

    return cases


def gen_hostile_pdfs(tmp: Path) -> list[tuple[str, Path]]:
    cases = []

    # 1. Cyclic PDF object (1 0 obj -> 1 0 R)
    p = tmp / "cyclic_obj.pdf"
    p.write_bytes(build_pdf_objects([b"1 0 R"], root_num=1))
    cases.append(("pdf:cyclic_obj", p))

    # 2. Cyclic page tree (Pages Kids contains itself)
    p = tmp / "cyclic_pages.pdf"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[2 0 R 3 0 R]/Count 2>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]>>",
    ], root_num=1))
    cases.append(("pdf:cyclic_page_tree", p))

    # 3. Cyclic Parent chain
    p = tmp / "cyclic_parent.pdf"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Parent 2 0 R/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/Contents 4 0 R>>",
        b"<</Length 20>>\nstream\nBT /F1 10 Tf (hi) Tj ET\nendstream",
    ], root_num=1))
    cases.append(("pdf:cyclic_parent", p))

    # 4. Self-referential Form XObject (single recursion A -> A)
    p = tmp / "cyclic_form_single.pdf"
    form_ops = b"BT /F1 10 Tf (Hello) Tj ET /Fm1 Do"
    page_ops = b"/Fm1 Do"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 4 0 R>>/XObject<</Fm1 5 0 R>>>>/Contents 6 0 R>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        f"<</Type/XObject/Subtype/Form/BBox[0 0 100 100]/Resources<</Font<</F1 4 0 R>>/XObject<</Fm1 5 0 R>>>>/Length {len(form_ops)}>>\nstream\n".encode() + form_ops + b"\nendstream",
        f"<</Length {len(page_ops)}>>\nstream\n".encode() + page_ops + b"\nendstream",
    ], root_num=1))
    cases.append(("pdf:cyclic_form_single", p))

    # 5. Exponential branching Form XObject (A -> A, A, A, A — 4^16 = 4 billion calls without cycle detection!)
    p = tmp / "cyclic_form_branching.pdf"
    form_ops = b"/Fm1 Do /Fm1 Do /Fm1 Do /Fm1 Do"
    page_ops = b"/Fm1 Do"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</XObject<</Fm1 4 0 R>>>>/Contents 5 0 R>>",
        f"<</Type/XObject/Subtype/Form/BBox[0 0 100 100]/Resources<</XObject<</Fm1 4 0 R>>>>/Length {len(form_ops)}>>\nstream\n".encode() + form_ops + b"\nendstream",
        f"<</Length {len(page_ops)}>>\nstream\n".encode() + page_ops + b"\nendstream",
    ], root_num=1))
    cases.append(("pdf:cyclic_form_branching", p))

    # 6. Cyclic Dests tree + Cyclic Outlines
    p = tmp / "cyclic_outlines_dests.pdf"
    ops = b"BT /F1 12 Tf 72 700 Td (Enough plain text on page one to pass the forty-character text check easily.) Tj ET"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R/Outlines 6 0 R/Dests 8 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 4 0 R>>>>/Contents 5 0 R>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        f"<</Length {len(ops)}>>\nstream\n".encode() + ops + b"\nendstream",
        b"<</Type/Outlines/First 7 0 R/Last 7 0 R>>",
        b"<</Title(Loop)/Parent 6 0 R/Next 7 0 R/First 7 0 R/Dest(d1)>>",
        b"<</Kids[8 0 R]/Names[(d1) [3 0 R /Fit]]>>",
    ], root_num=1))
    cases.append(("pdf:cyclic_outlines_dests", p))

    # 7. Huge declared /Length and Flate bomb stream
    p = tmp / "huge_length.pdf"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R>>",
        b"<</Length 999999999999>>\nstream\nBT ET\nendstream",
    ], root_num=1))
    cases.append(("pdf:huge_declared_length", p))

    # 8. PDF Flate stream bomb (200 MB zeroes compressed to ~200 KB)
    p = tmp / "flate_bomb.pdf"
    comp = zlib.compressobj(9)
    chunks = [comp.compress(b" " * (1024 * 1024)) for _ in range(200)]
    chunks.append(comp.flush())
    bomb_stream = b"".join(chunks)
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R>>",
        f"<</Filter/FlateDecode/Length {len(bomb_stream)}>>\nstream\n".encode() + bomb_stream + b"\nendstream",
    ], root_num=1))
    cases.append(("pdf:flate_bomb_200MB", p))

    # 9. Broken xref table
    p = tmp / "broken_xref.pdf"
    p.write_bytes(b"%PDF-1.5\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\nxref\n0 999999999\n0000000000 65535 f \ntrailer\n<</Size 999999999/Root 1 0 R>>\nstartxref\n9999999999\n%%EOF\n")
    cases.append(("pdf:broken_xref", p))

    # 10. Encrypted PDF (non-empty user password)
    p = tmp / "encrypted.pdf"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]>>",
        b"<</Filter/Standard/V 2/R 3/Length 128/P -4/O(12345678901234567890123456789012)/U(12345678901234567890123456789012)>>",
    ], root_num=1).replace(b"/Root 1 0 R>>", b"/Root 1 0 R/Encrypt 4 0 R>>"))
    cases.append(("pdf:encrypted", p))

    # 11. Truncated PDF
    p = tmp / "truncated.pdf"
    p.write_bytes(b"%PDF-1.5\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n2 0 obj\n<</Type/Pages/Kids[3 0 R")
    cases.append(("pdf:truncated", p))

    # 12. NaN and enormous numbers in content stream & MediaBox
    p = tmp / "nan_enormous.pdf"
    big_num = "9" * 500
    ops = (
        f"BT /F1 {big_num} Tf -{big_num} {big_num} Td "
        f"{big_num} 0 0 -{big_num} {big_num} -{big_num} Tm "
        f"{big_num} Tz {big_num} Tw {big_num} Tc {big_num} Ts "
        f"[ (Enough text to trigger paragraph extraction with extreme coordinates and numbers.) {big_num} ( More text here!) -{big_num} ] TJ "
        f"0 0 0 0 0 0 Tm /F1 -10 Tf (Negative font size text here too.) Tj ET"
    ).encode()
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        f"<</Type/Page/Parent 2 0 R/MediaBox[-{big_num} -{big_num} {big_num} {big_num}]/Resources<</Font<</F1 4 0 R>>>>/Contents 5 0 R>>".encode(),
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        f"<</Length {len(ops)}>>\nstream\n".encode() + ops + b"\nendstream",
    ], root_num=1))
    cases.append(("pdf:nan_enormous_numbers", p))

    # 13. Zero-width font
    p = tmp / "zero_width_font.pdf"
    ops = b"BT /F1 0 Tf 0 Tz 0 0 0 0 0 0 cm 72 700 Td (This text uses a zero-width font and zero font size to check division by zero.) Tj /F2 12 Tf (And a zero-width CID font check too!) Tj ET"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 4 0 R/F2 5 0 R>>>>/Contents 7 0 R>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/ZeroFont/FirstChar 0/LastChar 255/Widths[" + (b"0 " * 256) + b"]/FontDescriptor<</MissingWidth 0>>>>",
        b"<</Type/Font/Subtype/Type0/BaseFont/ZeroCID/Encoding/Identity-H/DescendantFonts[6 0 R]>>",
        b"<</Type/Font/Subtype/CIDFontType2/BaseFont/ZeroCID/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/FontDescriptor<</Type/FontDescriptor/FontName/ZeroCID>>/DW 0/W[0 65535 0]>>",
        f"<</Length {len(ops)}>>\nstream\n".encode() + ops + b"\nendstream",
    ], root_num=1))
    cases.append(("pdf:zero_width_font", p))

    # 14. PDF with image declaring 100,000 x 100,000 pixels
    p = tmp / "pdf_100k_image.pdf"
    ops = b"q 612 0 0 792 0 0 cm /Im0 Do Q BT /F1 12 Tf 72 700 Td (A page with a 100,000 by 100,000 pixel image XObject alongside readable text.) Tj ET"
    p.write_bytes(build_pdf_objects([
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F1 4 0 R>>/XObject<</Im0 5 0 R>>>>/Contents 6 0 R>>",
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
        b"<</Type/XObject/Subtype/Image/Width 100000/Height 100000/ColorSpace/DeviceRGB/BitsPerComponent 8/Length 4>>\nstream\n\x00\x00\x00\x00\nendstream",
        f"<</Length {len(ops)}>>\nstream\n".encode() + ops + b"\nendstream",
    ], root_num=1))
    cases.append(("pdf:image_100k_x_100k", p))

    return cases


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "all"
    blood_bin = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("blood/compare/importing/target/blood_worker")
    rust_bin = Path(sys.argv[3]) if len(sys.argv) > 3 else Path("blood/compare/importing/target/cargo/release/rust_worker")

    tmp = Path(tempfile.mkdtemp(prefix="inkling-limits-"))
    try:
        if mode in ("all", "memory", "memory-linux", "memory-mac"):
            print("=== MEMORY BENCHMARKS ===", flush=True)
            print(f"{'Case':<28} {'Size':>8} | {'Rust RSS':>9} {'Rust s':>7} {'Rust':>6} | {'Blood RSS':>9} {'Blood s':>7} {'Blood':>6}", flush=True)
            print("-" * 96, flush=True)

            def bench_case(label: str, path: Path, kind: str, run_blood: bool = True):
                sz_mb = path.stat().st_size / (1024 * 1024)
                rdir = tmp / "rlib"
                bdir = tmp / "blib"
                shutil.rmtree(rdir, ignore_errors=True)
                shutil.rmtree(bdir, ignore_errors=True)
                rdir.mkdir()
                bdir.mkdir()
                if kind == "pdf":
                    rc = run_measured([str(rust_bin), "prepare", str(path), str(rdir)])
                    if run_blood:
                        req = json.dumps({"op": "prepare", "dir": str(bdir), "file_path": str(path)}) + "\n"
                        bc = run_measured([str(blood_bin)], stdin_bytes=req.encode())
                    else:
                        bc = None
                elif kind == "epub":
                    rc = run_measured([str(rust_bin), "prepare", str(path), str(rdir)])
                    req = json.dumps({"op": "prepare", "dir": str(bdir), "file_path": str(path)}) + "\n"
                    bc = run_measured([str(blood_bin)], stdin_bytes=req.encode()) if run_blood else None
                elif kind == "html":
                    rc = run_measured([str(rust_bin), "article", str(path), str(rdir)])
                    req = json.dumps({"op": "article", "dir": str(bdir), "url": "https://example.com/article", "html_path": str(path), "picture_port": 0}) + "\n"
                    bc = run_measured([str(blood_bin)], stdin_bytes=req.encode()) if run_blood else None
                shutil.rmtree(rdir, ignore_errors=True)
                shutil.rmtree(bdir, ignore_errors=True)

                def fmt_status(res):
                    if res is None:
                        return "  N/A    ", "  N/A  ", " N/A  "
                    ok = isinstance(res["result"], dict) and res["result"].get("ok") is True
                    st = "TO" if res["timed_out"] else (f"SIG{-res['rc']}" if res["rc"] < 0 else ("OK" if ok else "ERR"))
                    return f"{res['peak_mib']:7.1f} M", f"{res['elapsed_s']:6.2f}s", f"{st:>6}"

                rr, rt, rs = fmt_status(rc)
                br, bt, bs = fmt_status(bc)
                print(f"{label:<28} {sz_mb:6.1f} M | {rr} {rt} {rs} | {br} {bt} {bs}", flush=True)
                if rc and rc["result"] and not rc["result"].get("ok"):
                    print(f"    Rust detail: {rc['result']} {rc['stderr']}", flush=True)
                if bc and bc["result"] and not bc["result"].get("ok"):
                    print(f"    Blood detail: {bc['result']} {bc['stderr']}", flush=True)

            run_pdf_blood = IS_MAC or mode == "memory-mac"
            if mode in ("all", "memory", "memory-linux", "memory-mac"):
                # PDF cases
                for label, fn in [
                    ("pdf:300_pages", lambda p: gen_text_pdf(p, 300)),
                    ("pdf:2000_pages", lambda p: gen_text_pdf(p, 2000)),
                    ("pdf:scanned_40MB", lambda p: gen_scanned_pdf(p, 40, 1024 * 1024)),
                    ("pdf:huge_stream_16MB", lambda p: gen_huge_stream_pdf(p, 16)),
                    ("pdf:large_cmap_100p", lambda p: gen_large_cmap_pdf(p, 100, 64)),
                ]:
                    p = tmp / f"{label.replace(':', '_')}.pdf"
                    fn(p)
                    bench_case(label, p, "pdf", run_blood=run_pdf_blood)
                    p.unlink(missing_ok=True)

            if mode in ("all", "memory", "memory-linux"):
                # EPUB cases
                for label, fn in [
                    ("epub:100MB_100img", lambda p: gen_epub(p, num_chapters=50, num_images=100, image_size=1024 * 1024, paras_per_chapter=10)),
                    ("epub:5000_chapters", lambda p: gen_epub(p, num_chapters=5000, num_images=0, paras_per_chapter=20)),
                    ("epub:500_pictures_50MB", lambda p: gen_epub(p, num_chapters=50, num_images=500, image_size=100 * 1024, paras_per_chapter=5)),
                ]:
                    p = tmp / f"{label.replace(':', '_')}.epub"
                    fn(p)
                    bench_case(label, p, "epub", run_blood=True)
                    p.unlink(missing_ok=True)

                # Web page cases
                for label, fn in [
                    ("html:25MB_prose", lambda p: gen_large_html(p, 25, "prose")),
                    ("html:25MB_long_prose", lambda p: gen_large_html(p, 25, "long_prose")),
                    ("html:25MB_spa_script", lambda p: gen_large_html(p, 25, "spa")),
                    ("html:7MB_prose", lambda p: gen_large_html(p, 7, "prose")),
                ]:
                    p = tmp / f"{label.replace(':', '_')}.html"
                    fn(p)
                    bench_case(label, p, "html", run_blood=True)
                    p.unlink(missing_ok=True)

        if mode in ("all", "hostile", "hostile-linux", "hostile-mac"):
            print("\n=== HOSTILE FILES ===", flush=True)
            print(f"{'Case':<30} | {'Rust':<18} {'RSS':>7} {'s':>6} | {'Blood':<18} {'RSS':>7} {'s':>6}", flush=True)
            print("-" * 104, flush=True)

            def run_hostile(label: str, path: Path, kind: str, run_blood: bool = True):
                rdir = tmp / "hrlib"
                bdir = tmp / "hblib"
                shutil.rmtree(rdir, ignore_errors=True)
                shutil.rmtree(bdir, ignore_errors=True)
                rdir.mkdir()
                bdir.mkdir()
                if kind in ("epub", "pdf"):
                    rc = run_measured([str(rust_bin), "prepare", str(path), str(rdir)], timeout_s=30)
                    req = json.dumps({"op": "prepare", "dir": str(bdir), "file_path": str(path)}) + "\n"
                    bc = run_measured([str(blood_bin)], stdin_bytes=req.encode(), timeout_s=30) if run_blood else None
                else:
                    rc = run_measured([str(rust_bin), "article", str(path), str(rdir)], timeout_s=30)
                    req = json.dumps({"op": "article", "dir": str(bdir), "url": "https://example.com/article", "html_path": str(path), "picture_port": 0}) + "\n"
                    bc = run_measured([str(blood_bin)], stdin_bytes=req.encode(), timeout_s=30) if run_blood else None

                # Check pixel bomb images saved
                r_imgs = list((rdir / "images").rglob("*")) if (rdir / "images").exists() else []
                b_imgs = list((bdir / "images").rglob("*")) if (bdir / "images").exists() else []
                r_imgs = [x for x in r_imgs if x.is_file()]
                b_imgs = [x for x in b_imgs if x.is_file()]

                shutil.rmtree(rdir, ignore_errors=True)
                shutil.rmtree(bdir, ignore_errors=True)

                def summ(res, imgs):
                    if res is None:
                        return "N/A", 0.0, 0.0
                    if res["timed_out"]:
                        return "TIMEOUT", res["peak_mib"], res["elapsed_s"]
                    if res["rc"] < 0:
                        return f"CRASH(SIG{-res['rc']})", res["peak_mib"], res["elapsed_s"]
                    if isinstance(res["result"], dict) and res["result"].get("ok"):
                        extra = f",img={len(imgs)}" if "pixel" in label else ""
                        return f"OK(ch={res['result'].get('chapters', '?')}{extra})", res["peak_mib"], res["elapsed_s"]
                    err = ""
                    if isinstance(res["result"], dict):
                        err = str(res["result"].get("error", ""))[:12]
                    return f"ERR({err})", res["peak_mib"], res["elapsed_s"]

                rs, rr, rt = summ(rc, r_imgs)
                bs, br, bt = summ(bc, b_imgs)
                print(f"{label:<30} | {rs:<18} {rr:6.1f}M {rt:5.2f}s | {bs:<18} {br:6.1f}M {bt:5.2f}s", flush=True)

            if mode in ("all", "hostile", "hostile-linux"):
                for label, p in gen_hostile_epubs(tmp):
                    run_hostile(label, p, "epub", run_blood=True)
                    p.unlink(missing_ok=True)
                for label, p in gen_hostile_htmls(tmp):
                    run_hostile(label, p, "html", run_blood=True)
                    p.unlink(missing_ok=True)
            if mode in ("all", "hostile", "hostile-linux", "hostile-mac"):
                run_pdf_blood = IS_MAC or mode == "hostile-mac"
                for label, p in gen_hostile_pdfs(tmp):
                    run_hostile(label, p, "pdf", run_blood=run_pdf_blood)
                    p.unlink(missing_ok=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
