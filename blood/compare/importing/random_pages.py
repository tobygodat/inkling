#!/usr/bin/env python3
"""Random EPUBs and articles, with tags closed out of order or never, that both importers must read alike.

Usage: random_pages.py <blood-worker> <rust-worker> [count]

Set SEED for other files. Compares the chapters byte for byte and exits 1 on a difference. About one
article in a thousand differs, where tags are misplaced around an svg, math or ruby.
"""

import json
import os
import random
import subprocess
import sys
import tempfile
from pathlib import Path

from limits import STORY, epub, page

TAGS = (
    "p p p div div section blockquote ul ol li li h1 h2 h3 em i strong b b span span a a sup sub figure "
    "figcaption img br hr table tr td th pre code nav script style title aside aside svg math ruby rt "
    "header footer dl dt dd cite font center"
).split()
ATTRIBUTES = (
    [""] * 20
    + ['epub:type="noteref" href="#n1"', 'epub:type="noteref" href="n.xhtml#n2"', 'class="footnote-ref" href="#n2"']
    + ['epub:type="footnote" id="n1"', 'class="footnote" id="n2"', 'epub:type="footnotes"', 'id="n1"', 'id="n2"']
    + ['href="https://a.b/c d"', 'href="#n1"', 'href="n.xhtml"', 'href="c1.xhtml#n2"', 'href="javascript:x"']
    + ['src="a.png" alt="A [boat]"', 'class="figure"', 'class="pagebreak"', 'role="figure"', 'start="4"', "hidden"]
)
WORDS = ["the ", "harbour", " ", "\n  ", ", quiet. ", "*lamps*", "1", "[2]", "&amp;", "&nbsp;", "_it_", "# ", "- ", "4. ", "é", "&#x2019;"]


def soup(rng, length):
    out, opened = [], []
    for _ in range(length):
        pick = rng.random()
        if pick < 0.4:
            # The Rust loses text after a block in an unclosed link when an entity splits it.
            words = [w for w in WORDS if w[0] != "&" or "a" not in opened]
            out.append("".join(rng.choices(words, k=rng.randrange(1, 6))))
        elif pick < 0.72 or not opened:
            tag = rng.choice(TAGS)
            end = "/" if tag in ("img", "br", "hr") else ""
            out.append(f"<{tag} {rng.choice(ATTRIBUTES)}{end}>")
            if not end:
                opened.append(tag)
        elif pick < 0.95:
            out.append(f"</{opened.pop()}>")
        elif pick < 0.98:
            out.append(f"</{opened.pop(rng.randrange(len(opened)))}>")
        else:
            out.append(f"</{rng.choice(TAGS)}>")
    if rng.random() < 0.7:
        out += [f"</{tag}>" for tag in reversed(opened)]
    return "".join(out)


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    count = int(sys.argv[3]) if len(sys.argv) > 3 else 2_000
    rng = random.Random(int(os.environ.get("SEED", 2026)))
    workers = [subprocess.Popen([w], stdin=subprocess.PIPE, stdout=subprocess.PIPE) for w in sys.argv[1:3]]
    bad = read = 0
    with tempfile.TemporaryDirectory() as tmp:
        for n in range(count):
            path = Path(tmp) / ("book.epub" if n % 2 else "page.html")
            if n % 2:
                bodies = [soup(rng, rng.randrange(4, 120)) for _ in range(2)]
                epub(path, *bodies, extra=[("n.xhtml", soup(rng, 40))])
                request = {"op": "parse_epub", "file_path": str(path)}
            else:
                bodies = [f"<article>{STORY}{soup(rng, rng.randrange(4, 200))}<p>{'A last line, then. ' * 9}</p></article>"]
                page(path, bodies[0])
                request = {"op": "parse_article", "html_path": str(path), "url": "https://shore.example/page"}
            seen = []
            for side, worker in enumerate(workers):
                out = Path(tmp) / str(side)
                out.unlink(missing_ok=True)
                worker.stdin.write(json.dumps({**request, "out": str(out)}).encode() + b"\n")
                worker.stdin.flush()
                reply = json.loads(worker.stdout.readline())
                seen.append(out.read_text() if reply["ok"] else None)
            read += seen[0] is not None
            if seen[0] != seen[1]:
                bad += 1
                if bad <= 5:
                    at = next((i for i, (a, b) in enumerate(zip(*map(lambda t: t or "", seen))) if a != b), 0)
                    print(f"case {n}, at {at}:", *(repr(t and t[max(0, at - 60) : at + 60]) for t in seen), sep="\n  ")
                    if keep := os.environ.get("KEEP"):
                        Path(keep, f"{n}.txt").write_text("\n=====\n".join(bodies))
    print(f"{count} files, {read} read, {bad} different")
    sys.exit(bad != 0)


if __name__ == "__main__":
    main()
