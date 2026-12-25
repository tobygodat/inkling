"""An EPUB with a passage as its middle chapter: book.py <text, one paragraph a line> <out.epub> plain|cast|other

`plain` holds only the passage, so the whole book can be recorded. The other two hold the book
around it as well, since a cast is worked out from the whole book."""
import html, sys, zipfile
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
# About two minutes each. Captions of missing pictures are left out.
mode = sys.argv[3]
first, last, title = {
    "plain": ("IT is a truth", "“I see no occasion", "Chapter I"),
    "cast": ("“I hope Mr. Bingley will like it", "“I am sorry to hear that", "Chapter II"),
    "other": ("Poor Jo blushed till", "“Doing nicely, sir.”", "Chapter Five"),
}[mode]
start = next(i for i, l in enumerate(lines) if l.startswith(first))
end = next(i for i, l in enumerate(lines) if i > start and l.startswith(last))
def page(name, some):
    kept = [l for l in some if l and "[Copyright" not in l and l != "“He came down to see the place”"]
    body = "".join(f"<p>{html.escape(l)}</p>" for l in kept)
    return f'<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>{name}</title></head><body><h1>{name}</h1>{body}</body></html>'
pages = [page(title, lines[start : end + 1])]
if mode != "plain": pages = [page("Before", lines[:start])] + pages + [page("After", lines[end + 1 :])]
items = "".join(f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(len(pages)))
spine = "".join(f'<itemref idref="c{i}"/>' for i in range(len(pages)))
files = {
    "mimetype": "application/epub+zip",
    "META-INF/container.xml": '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="b.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
    "b.opf": f'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="i"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="i">{mode}</dc:identifier><dc:title>Passage</dc:title><dc:creator>Public domain</dc:creator><dc:language>en</dc:language></metadata><manifest>{items}</manifest><spine>{spine}</spine></package>',
} | {f"c{i}.xhtml": p for i, p in enumerate(pages)}
with zipfile.ZipFile(sys.argv[2], "w") as z:
    for name, text in files.items():
        z.writestr(name, text, zipfile.ZIP_STORED)
