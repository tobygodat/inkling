"""An EPUB of the opening of public-domain.txt: book.py <public-domain.txt> <out.epub> plain|cast"""
import html, sys, zipfile
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
# About two minutes each: the opening, and a talk between people the text names, for a full cast.
# Captions of missing pictures are left out.
first, last = {"plain": ("IT is a truth", "“I see no occasion"), "cast": ("“I hope Mr. Bingley will like it", "“I am sorry to hear that")}[sys.argv[3]]
start = next(i for i, l in enumerate(lines) if l.startswith(first))
end = next(i for i, l in enumerate(lines) if i > start and l.startswith(last))
words = [l for l in lines[start : end + 1] if l and "[Copyright" not in l and l != "“He came down to see the place”"]
title = {"plain": "Chapter I", "cast": "Chapter II"}[sys.argv[3]]
page = "".join(f"<p>{html.escape(l)}</p>" for l in words)
files = {
    "mimetype": "application/epub+zip",
    "META-INF/container.xml": '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="b.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
    "b.opf": '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="i"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="i">pride</dc:identifier><dc:title>Pride and Prejudice</dc:title><dc:creator>Jane Austen</dc:creator><dc:language>en</dc:language></metadata><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c"/></spine></package>',
    "c.xhtml": f'<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>{title}</title></head><body><h1>{title}</h1>{page}</body></html>',
}
with zipfile.ZipFile(sys.argv[2], "w") as z:
    for name, text in files.items():
        z.writestr(name, text, zipfile.ZIP_STORED)
