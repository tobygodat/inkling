#!/usr/bin/env python3
"""Large, deep and repetitive EPUBs and articles that both importers must read alike.

Usage: limits.py <blood-worker> <rust-worker> [case...]

Runs each file through both workers, Blood's with a 512 KB stack, compares the chapters byte for byte
and prints seconds and peak memory. Exits 1 on a difference, a refusal, a crash or a timeout.
"""

import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import zipfile
from pathlib import Path

TIMEOUT_S = int(os.environ.get("LIMITS_TIMEOUT", "120"))
# Blood imports on an iPhone's background thread; the Rust recurses and needs more on the deep files.
STACKS_KB = {"blood": 512, "rust": 65_536}

LINE = (
    "The harbour was quiet that morning, and the boats, which had been out all night, "
    "came back one by one with their lamps still lit. "
)
STORY = "<h1>A quiet harbour</h1>" + "".join(f"<p>{LINE * 4}Number {i}.</p>" for i in range(12))
SPAN = "<span>" + "harbour lamps, " * 10 + "</span>"


def epub(path, *bodies, extra=()):
    names = [f"c{i}.xhtml" for i in range(len(bodies))]
    files = [*zip(names, bodies), *extra]
    items = "".join(
        f'<item id="i{i}" href="{name}" media-type="application/xhtml+xml"/>' for i, (name, _) in enumerate(files)
    )
    refs = "".join(f'<itemref idref="i{i}"/>' for i in range(len(files)))
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        z.writestr("mimetype", "application/epub+zip")
        z.writestr(
            "META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="c.opf"/></rootfiles></container>',
        )
        z.writestr(
            "c.opf",
            '<package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>T</dc:title></metadata>'
            f"<manifest>{items}</manifest><spine>{refs}</spine></package>",
        )
        for name, body in files:
            z.writestr(
                name,
                '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
                f"<body>{body}</body></html>",
            )


def page(path, body):
    path.write_text(f"<!doctype html><html><head><title>Page</title></head><body>{body}</body></html>")


def numbered(text, count):
    return "".join(text.format(i) for i in range(count))


def notes(path):
    note = numbered("<p>Note sentence {} with some words to fill it out.</p>", 18_000)
    epub(
        path,
        *(
            f'<h1>C{i}</h1><p>Text<a epub:type="noteref" href="n.xhtml#n1">1</a> more.</p>'
            for i in range(400)
        ),
        extra=[("n.xhtml", f'<aside epub:type="footnote" id="n1">{note}</aside>')],
    )


CASES = {
    "spans.epub": lambda p: epub(p, "<h1>One</h1><p>" + numbered("<span>w{} </span>", 300_000) + "</p>"),
    "characters.epub": lambda p: epub(
        p, "<h1>One</h1><p>" + ("<span>" + "abcdefgh " * 11 + "xy </span>") * 300_000 + "</p>"
    ),
    "paragraphs.epub": lambda p: epub(p, "<h1>One</h1>" + numbered("<p>word <i>{}</i></p>\n", 400_000)),
    "open-paragraphs.epub": lambda p: epub(p, numbered("<p>Paragraph {} of the unclosed ones here.", 1_500)),
    "divs-600.epub": lambda p: epub(
        p,
        "<h1>One</h1><p>before</p>"
        + "<div>" * 600
        + "<script>var secret = 1;</script><style>x{}</style><p>inside</p>"
        + "</div>" * 600
        + "<p>after</p>",
    ),
    "divs-20000.epub": lambda p: epub(
        p, "<h1>One</h1>" + "<div>t " * 20_000 + "</div>" * 20_000 + "<p>x</p>"
    ),
    "styles-20000.epub": lambda p: epub(
        p, "<h1>One</h1><p>" + "<b>t <i>u " * 10_000 + "</i></b>" * 10_000 + "</p><p>x</p>"
    ),
    "links-20000.epub": lambda p: epub(
        p, "<h1>One</h1><p>" + '<a href="https://a.b/">t ' * 20_000 + "</a>" * 20_000 + "</p><p>x</p>"
    ),
    "notes.epub": notes,
    "spans.html": lambda p: page(p, "<article><h1>T</h1>" + ("<p>" + SPAN * 100 + "</p>") * 1_200 + "</article>"),
    "spans-one-paragraph.html": lambda p: page(p, "<article><h1>T</h1><p>" + SPAN * 120_000 + "</p></article>"),
    "spans-one-div.html": lambda p: page(p, "<article><h1>T</h1><div>" + SPAN * 120_000 + "</div></article>"),
    "comments-400.html": lambda p: page(
        p,
        f"<article>{STORY}</article><div>"
        + numbered('<div class="comment"><p>Reply {} says something, more or less, about it.</p>', 400)
        + "</div>" * 401,
    ),
    "comments-3000.html": lambda p: page(
        p,
        f"<article>{STORY}</article><div>"
        + numbered('<div class="comment"><p>Reply {}, hm.</p>', 3_000)
        + "</div>" * 3_001,
    ),
    "fonts-300.html": lambda p: page(p, f"<article>{STORY}" + "<font color=red>x" * 300 + "</article>"),
    "fonts-distinct.html": lambda p: page(p, "<article>" + numbered("<p><font size={}>" + LINE * 3 + "</p>", 300) + "</article>"),
    "nodes-900000.html": lambda p: page(p, f"<article>{STORY}</article><ul>" + "<li><b>x</b></li>" * 300_000 + "</ul>"),
    "attributes-300.html": lambda p: page(
        p, f"<article {numbered('data-a{0}=v{0} ', 300)}>{STORY}</article>"
    ),
    "attributes-50000.html": lambda p: page(
        p, f"<article>{STORY}</article><div {numbered('data-a{0}=v{0} ', 50_000)}>x</div>"
    ),
    "inside-divs-2000.html": lambda p: page(p, "<div>" * 2_000 + f"<article>{STORY}</article>" + "</div>" * 2_000),
    "inside-divs-10000.html": lambda p: page(p, "<div>" * 10_000 + f"<article>{STORY}</article>" + "</div>" * 10_000),
}


def run(worker, request, out, stack):
    """Seconds and peak MB for one import, and the reply to a second one that writes its chapters to `out`."""
    script = f'ulimit -s {stack} && ulimit -v {4 << 20} && exec "$1"'
    p = subprocess.Popen(["/bin/sh", "-c", script, "_", worker], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    late = threading.Timer(TIMEOUT_S, p.kill)
    late.start()

    def ask(request):
        try:
            p.stdin.write(json.dumps(request).encode() + b"\n")
            p.stdin.flush()
        except BrokenPipeError:
            pass
        return p.stdout.readline()

    try:
        ask({"op": "ping"})
        start = time.monotonic()
        reply = ask(request)
        seconds = time.monotonic() - start
        if not reply:
            why = f"over {TIMEOUT_S} s" if seconds >= TIMEOUT_S - 1 else "crashed"
            return seconds, 0, {"ok": False, "error": why}
        status = Path(f"/proc/{p.pid}/status").read_text()
        peak = int(status.split("VmHWM:")[1].split()[0]) // 1024
        late.cancel()
        if json.loads(reply).get("ok"):
            ask({**request, "out": str(out)})
        return seconds, peak, json.loads(reply)
    finally:
        late.cancel()
        p.kill()
        p.wait()


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    workers = {"blood": sys.argv[1], "rust": sys.argv[2]}
    wanted = sys.argv[3:] or list(CASES)
    bad = 0
    print(f"{'case':28}{'blood s':>9}{'MB':>7}{'rust s':>9}{'MB':>7}{'blood chars':>13}{'rust chars':>12}")
    with tempfile.TemporaryDirectory() as tmp:
        for name in wanted:
            path = Path(tmp) / name
            CASES[name](path)
            seen = {}
            for side, worker in workers.items():
                out = Path(tmp) / f"{side}.txt"
                out.unlink(missing_ok=True)
                epub_file = name.endswith(".epub")
                request = {"op": "parse_epub" if epub_file else "parse_article"}
                request["file_path" if epub_file else "html_path"] = str(path)
                seconds, peak, reply = run(worker, request, out, STACKS_KB[side])
                text = out.read_text() if out.exists() else None
                seen[side] = (seconds, peak, reply, text)
            path.unlink()
            (bs, bm, breply, btext), (rs, rm, rreply, rtext) = seen["blood"], seen["rust"]
            same = btext is not None and btext == rtext
            bad += not same
            count = lambda text: "-" if text is None else len(text)
            print(
                f"{name:28}{bs:9.2f}{bm:7.0f}{rs:9.2f}{rm:7.0f}{count(btext):>13}{count(rtext):>12}"
                f"  {'same' if same else 'DIFFERENT ' + str(breply.get('error') or rreply.get('error') or '')}",
                flush=True,
            )
    sys.exit(bad != 0)


if __name__ == "__main__":
    main()
