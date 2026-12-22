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
python3 fuzz.py
```

The reference uses the checkout's pdf.rs, including its tests and PDF builder, and epub.rs's collapse function. The replacement Doc sink collects paragraphs before Markdown escaping. The one-page import example comes from import.rs. The test fixture builder also writes the two- and three-page PDFs under tmp. The generated set includes twenty seeded variations on TJ spacing, twelve cupsfilter documents, six layouts, outlines, encryption, filters, font encodings, a broken startxref and an object stream.

On this Mac 54 of 61 results matched exactly, including RFC 2616, all three original examples, revisions 2–6 with empty user passwords and a locked PDF. The other seven are asserted separately against the source text.

- ASCIIHex.pdf and RunLength.pdf give NoText in Rust. lopdf 0.42's Stream::decompressed_content handles only Flate, LZW and ASCII85. Both Quartz results match the unfiltered canvas0 document, beginning with “Running title, issue 0”.
- damaged.pdf points startxref at byte 1. Rust returns Unreadable. Quartz reconstructs canvas0.
- The four cid- PDFs use UniJIS-UCS2-H, UniKS-UCS2-H and UniGB-UCS2-H. PdfCIDFont::new panics on named encodings other than Identity-H/V and the Rust wrapper returns Unreadable. Blood returns the eight input lines, including “日本語の文章です”, “한국어 문서입니다”, “简体中文的文章” and “繁體中文的文章”.

The mutation driver uses distinct byte sequences under a three-second per-call alarm. On the final run 60,506 returned Unreadable, 11,059 NoText and 28,435 still contained readable text. No trap or timeout. Counts can change with local PDF generators.

## Integration

Call pdftext.parse(bytes) with pdftext.CG provided at the application root. The Parsed value has optional title and author and sections with optional title and plain paragraphs. The errors are NoText and Unreadable, with no underlying library message. The comparison export returns the JSON length and copies up to the supplied buffer capacity. No host contract changes.

The lexer is adapted from Anomaly Blood v0.0.19 pkg/pdf/lexer.blood because its token and decoder APIs are private. From blood/, regenerate tables with python3 compare/pdf/tables.py after cargo fetch and python3 compare/pdf/cmaps.py with Homebrew Poppler data installed. The generated tables are compiled into the package. Quartz supplies object and stream decoding, cross-reference repair and empty-password decryption on Apple platforms. Link CoreGraphics, CoreFoundation and Security when consuming the iOS archive. Quartz allocates decoded data before Blood can apply its stream limit. The mutation run does not establish a hard memory bound on the native decoder. Predefined CMaps cover the families listed in cmaps.py. Legacy CID fallback uses one BMP code point per CID. Explicit ToUnicode supports surrogate pairs and multi-character destinations.
