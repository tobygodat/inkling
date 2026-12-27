# iPhone reading faces

The main iPhone app registers these unmodified fonts for its own process. It ships
the license files alongside the fonts. The Share extension does not need them.

| Family | Files | Source | SIL Open Font License 1.1 |
| --- | --- | --- | --- |
| Literata 3.103 | Variable roman and italic, including weight 700 | [Google Fonts](https://github.com/google/fonts/tree/main/ofl/literata) | [Literata](Literata-OFL.txt) |
| Atkinson Hyperlegible 1.006 | Regular, italic, bold, bold italic | [Google Fonts](https://github.com/google/fonts/tree/main/ofl/atkinsonhyperlegible) | [Braille Institute](AtkinsonHyperlegible-OFL.txt) |
| Source Serif 4.005 | Bold and bold italic supplement the existing regular, italic and semibold | [Adobe](https://github.com/adobe-fonts/source-serif/tree/release/TTF) | [Adobe](../../apple/fonts/SourceSerif4-OFL.md) |

[Inter](../../apple/fonts/Inter-OFL.txt) remains the bundled interface face.
The other reading families come from iOS. TextKit supplies missing glyphs
through the system cascade, including Greek and Cyrillic for Atkinson.
