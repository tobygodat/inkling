# Reading faces

The iPhone and Mac apps register these unmodified fonts for their own process. It ships
the license files alongside the fonts. The Share extension does not need them.

| Family | Files | Source | SIL Open Font License 1.1 |
| --- | --- | --- | --- |
| Literata 3.103 | Variable roman and italic, including weight 700 | [Google Fonts](https://github.com/google/fonts/tree/main/ofl/literata) | [Literata](Literata-OFL.txt) |
| Atkinson Hyperlegible 1.006 | Regular, italic, bold, bold italic | [Google Fonts](https://github.com/google/fonts/tree/main/ofl/atkinsonhyperlegible) | [Braille Institute](AtkinsonHyperlegible-OFL.txt) |
| Source Serif 4.005 | Bold and bold italic supplement the existing regular, italic and semibold | [Adobe](https://github.com/adobe-fonts/source-serif/tree/release/TTF) | [Adobe](../../apple/fonts/SourceSerif4-OFL.md) |

[Inter](../../apple/fonts/Inter-OFL.txt) remains the bundled interface face.
The Mac does not register the two bold Source Serif files. The other reading families come
with iOS and macOS. TextKit supplies missing glyphs
through the system cascade, including Greek and Cyrillic for Atkinson.
