# PDF reference comparison

From blood/ on macOS with Blood 0.0.19, rustup, cupsfilter and uv installed, start with a fresh compare/pdf/tmp directory.

```sh
export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:$PATH"
mkdir -p compare/pdf/tmp
blood build pdftext --emit cdylib -o compare/pdf/tmp/pdf.dylib
cd compare/pdf
curl -fsSL https://www.rfc-editor.org/rfc/rfc2616.pdf -o tmp/rfc2616.pdf
uv venv tmp/venv
uv pip install --python tmp/venv/bin/python pikepdf==10.18.5 reportlab==5.2.0
tmp/venv/bin/python generate.py
python3 reference.py
python3 compare.py
python3 limits.py
python3 fuzz.py
```

The reference uses the checkout's pdf.rs, including its tests and PDF builder, and epub.rs's collapse function. The replacement Doc sink collects paragraphs before Markdown escaping. The one-page import example comes from import.rs. The test fixture builder also writes the two- and three-page PDFs under tmp. The generated set includes twenty seeded variations on TJ spacing, twelve cupsfilter documents, six layouts, outlines, encryption, filters, font encodings, a broken startxref and an object stream.

On this Mac 54 of 61 results matched exactly, including RFC 2616, all three original examples, revisions 2–6 with empty user passwords and a locked PDF. The other seven are asserted separately against the source text.

- ASCIIHex.pdf and RunLength.pdf give NoText in Rust. lopdf 0.42's Stream::decompressed_content handles only Flate, LZW and ASCII85. Both Quartz results match the unfiltered canvas0 document, beginning with “Running title, issue 0”.
- damaged.pdf points startxref at byte 1. Rust returns Unreadable. Quartz reconstructs canvas0.
- The four cid- PDFs use UniJIS-UCS2-H, UniKS-UCS2-H and UniGB-UCS2-H. PdfCIDFont::new panics on named encodings other than Identity-H/V and the Rust wrapper returns Unreadable. Blood returns the eight input lines, including “日本語の文章です”, “한국어 문서입니다”, “简体中文的文章” and “繁體中文的文章”.

The mutation driver uses distinct byte sequences under a three-second per-call alarm. On the last run, on a GitHub Mac, 39,619 returned Unreadable, 14,922 NoText and 45,459 still contained readable text. No trap or timeout. Counts can change with local PDF generators.

## Damaged and very large files

A bad token, font entry, font or page costs only itself, and the text around it is kept. A file needing a password is Unreadable and one with no readable page is NoText. content.blood lists the limits. They bound the work done for a page and for the document, and the bytes held at once; at any of them the text read so far is kept.

limits.py downloads five arXiv papers that reached the old limits and compares their words with Rust's. It then generates long, damaged and hostile files, and prints the time and peak memory of each in a process of its own. A file that needs over 500 MB fails the script, apart from the bomb: 1 MB that unpacks to 1 GB. Quartz unpacks a stream before it tells its length, so that takes 1,055 MB until the stream is dropped. The two versions differ on purpose in these ways.

- Rust caches a page's fonts by resource name, so a form whose /F1 is another font than the page's is read with the page's. That garbles figures in three of the papers. Blood goes by the font object.
- Rust splits 0.5.1 into two numbers. Blood reads 0.5 and drops the rest.
- Rust stops a page at its first bad operation. Blood goes on after it.
- Rust returns Unreadable for some fonts with thousands of ranges or an encoding it lacks.
- A Type 3 or Type 1 name such as /a34 is a dingbat only in a Dingbats font, as in Rust. Rust reads it as one in any Type1C font, and so does Blood.

## Integration

Call pdftext.parse(bytes) with pdftext.CG provided at the application root. The Parsed value has optional title and author and sections with optional title and plain paragraphs. The errors are NoText and Unreadable, with no underlying library message. The comparison export returns the JSON length and copies up to the supplied buffer capacity. No host contract changes.

The lexer is adapted from Anomaly Blood v0.0.19 pkg/pdf/lexer.blood because its token and decoder APIs are private. From blood/, regenerate tables with python3 compare/pdf/tables.py after cargo fetch and python3 compare/pdf/cmaps.py with Homebrew Poppler data installed. The generated tables are compiled into the package. Quartz supplies object and stream decoding, cross-reference repair and empty-password decryption on Apple platforms. Link CoreGraphics, CoreFoundation and Security when consuming the iOS archive. Quartz allocates decoded data before Blood can apply its stream limit. The mutation run does not establish a hard memory bound on the native decoder. Predefined CMaps cover the families listed in cmaps.py. Legacy CID fallback uses one BMP code point per CID. Explicit ToUnicode supports surrogate pairs and multi-character destinations.

## Local system corpus

After the setup above, run `tmp/venv/bin/python system.py` from this directory with Poppler's pdftotext available. The path manifest pins the 605 distinct local PDFs by position, including the installed dictionary asset. A missing file or duplicate fails the run. No system document is checked in or modified. Four Rust processes run in private directories while Blood reads the same bytes. The script asserts the following results and checks every output paragraph for C0 and C1 controls.

- 575 match exactly. In another 25 the only difference is an indirect Info Title. Quartz resolves it and Rust returns None.
- Two regulatory documents (301 and 318) have the Apple logo U+F8FF where Rust prints an exclamation mark, five and four times respectively.
- bash.pdf and rose94.pdf use Symbol and renamed copies such as Symbol~39. The old fallback interpreted EF as a missing StandardEncoding glyph and B3 as a double dagger. Rust gives ï and ³ for these aliases. On the original bash.pdf, pdftotext -raw omits the renamed bars and prints “n must be ‡ 1”. After normalizing only the font names, pdftotext finds 18 and 7 Symbol brace-extension strokes (Adobe U+F8F4) and both ≥ signs. Blood uses | as the plain-text equivalent of this vertical stroke, giving || in shell expressions. Restored Symbol widths also remove one space before a comma in bash.pdf.
- The New Oxford American Dictionary's fbm_howToUse_2.pdf (351) has 53 additional spaces and 592 paragraphs in Blood versus 594 in Rust. For example “rleł , Jubal” has a separate, unmapped CID 3 before the comma. Its /W entry is 3 3 395, a singleton inclusive range. In pdf-extract 0.12.1 src/lib.rs lines 1025–1032 the range branch reads all three operands from w[i] and uses an exclusive upper bound. It inserts no widths, leaving the default 1000. The script rewrites the 15 ranges to equivalent arrays such as 3 [395] without changing any text operators. Rust then matches Blood exactly and Blood stays unchanged. Both forms retain the 395-unit advance even though no Unicode text is available for this glyph.
