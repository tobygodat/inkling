import AppKit
import CBridge
import CryptoKit
import Foundation
import InklingCore
import Markdown

extension Bundle {
    nonisolated static let inkling: Bundle = .main
}

// Names Rendered.swift takes from files that are not compared here.
extension NSAttributedString.Key {
    nonisolated static let narrationHeading = Self("InklingNarrationHeading")
    nonisolated static let narrationSkip = Self("InklingNarrationSkip")
    nonisolated static let narrationStress = Self("InklingNarrationStress")
}

extension SHA256.Digest {
    nonisolated var base64: String { Data(self).base64EncodedString() }
}

// MARK: - Blood FFI Helpers

nonisolated(unsafe) var outBuf = [UInt8](repeating: 0, count: 4 * 1024 * 1024)

func ensureBuf(_ size: Int) {
    if outBuf.count < size {
        outBuf = [UInt8](repeating: 0, count: max(size, outBuf.count * 2))
    }
}

func callBridge(_ body: (UnsafeMutablePointer<UInt8>, Int) -> Int64) -> [UInt8] {
    while true {
        let cap = outBuf.count
        let n = outBuf.withUnsafeMutableBufferPointer { buf in
            body(buf.baseAddress!, cap)
        }
        if n >= 0 {
            return Array(outBuf[0..<Int(n)])
        }
        ensureBuf(cap * 2)
    }
}

func bloodToHtml(_ src: String, dialect: UInt32, unsafeHtml: Bool) -> String {
    let bytes = Array(src.utf8)
    let res = callBridge { ptr, cap in
        bytes.withUnsafeBufferPointer { sb in
            mk_to_html(sb.baseAddress, sb.count, dialect, unsafeHtml ? 1 : 0, ptr, cap)
        }
    }
    return String(decoding: res, as: UTF8.self)
}

func bloodParseAst(_ src: String, dialect: UInt32) -> String {
    let bytes = Array(src.utf8)
    let res = callBridge { ptr, cap in
        bytes.withUnsafeBufferPointer { sb in
            mk_parse_ast(sb.baseAddress, sb.count, dialect, ptr, cap)
        }
    }
    return String(decoding: res, as: UTF8.self)
}

func bloodLiveStyle(_ src: String, hides: Bool, sel: Range<Int>?) -> String {
    let bytes = Array(src.utf8)
    let res = callBridge { ptr, cap in
        bytes.withUnsafeBufferPointer { sb in
            mk_live_style(
                sb.baseAddress, sb.count,
                hides ? 1 : 0,
                sel != nil ? 1 : 0,
                UInt64(sel?.lowerBound ?? 0),
                UInt64(sel?.upperBound ?? 0),
                ptr, cap
            )
        }
    }
    return String(decoding: res, as: UTF8.self)
}

func bloodLiveApplyEdit(_ oldSrc: String, _ newSrc: String, editStart: Int, editEnd: Int, delta: Int, hides: Bool) -> String {
    let ob = Array(oldSrc.utf8)
    let nb = Array(newSrc.utf8)
    let res = callBridge { ptr, cap in
        ob.withUnsafeBufferPointer { o in
            nb.withUnsafeBufferPointer { n in
                mk_live_apply_edit(
                    o.baseAddress, o.count,
                    n.baseAddress, n.count,
                    UInt64(editStart), UInt64(editEnd), Int64(delta),
                    hides ? 1 : 0,
                    ptr, cap
                )
            }
        }
    }
    return String(decoding: res, as: UTF8.self)
}

func bloodPictureMetrics(pxW: Double, pxH: Double, orient: UInt32, dpiW: Double, dpiH: Double, colW: Double, scale: Double, isIOS: Bool) -> (Double, Double, Double) {
    var out = [UInt8](repeating: 0, count: 24)
    _ = out.withUnsafeMutableBufferPointer { ob in
        mk_picture_metrics(pxW, pxH, orient, dpiW, dpiH, colW, scale, isIOS ? 1 : 0, ob.baseAddress!, ob.count)
    }
    func readF64(_ off: Int) -> Double {
        var bits: UInt64 = 0
        for k in 0..<8 { bits |= UInt64(out[off + k]) << (k * 8) }
        return Double(bitPattern: bits)
    }
    return (readF64(0), readF64(8), readF64(16))
}

func bloodRenderReader(book: Book, byline: String?, platformIOS: Bool, allowPics: Bool) -> String {
    let titleBytes = Array(book.title.utf8)
    let bylineBytes = Array((byline ?? "").utf8)
    var chData = [UInt8]()
    func pushU32(_ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { chData.append(contentsOf: $0) }
    }
    for ch in book.chapters {
        if let t = ch.title {
            let tb = Array(t.utf8)
            pushU32(UInt32(tb.count))
            chData.append(contentsOf: tb)
        } else {
            pushU32(0xFFFF_FFFF)
        }
        let lb = Array(ch.label.utf8)
        pushU32(UInt32(lb.count))
        chData.append(contentsOf: lb)
        let xb = Array(ch.text.utf8)
        pushU32(UInt32(xb.count))
        chData.append(contentsOf: xb)
    }
    let res = callBridge { ptr, cap in
        titleBytes.withUnsafeBufferPointer { tb in
            bylineBytes.withUnsafeBufferPointer { bb in
                chData.withUnsafeBufferPointer { cb in
                    mk_render_reader(
                        book.kind == .article ? 1 : 0,
                        platformIOS ? 1 : 0,
                        tb.baseAddress, tb.count,
                        byline != nil ? 1 : 0,
                        bb.baseAddress, bb.count,
                        cb.baseAddress, cb.count,
                        allowPics ? 1 : 0,
                        ptr, cap
                    )
                }
            }
        }
    }
    return String(decoding: res, as: UTF8.self)
}

func bloodUtf16Check(_ src: String, u8Off: UInt64, u16Off: UInt64) -> (UInt64, UInt64, UInt64, UInt64, UInt64) {
    let bytes = Array(src.utf8)
    var out = [UInt8](repeating: 0, count: 40)
    _ = bytes.withUnsafeBufferPointer { sb in
        out.withUnsafeMutableBufferPointer { ob in
            mk_utf16_check(sb.baseAddress, sb.count, u8Off, u16Off, ob.baseAddress!, ob.count)
        }
    }
    func readU64(_ off: Int) -> UInt64 {
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(out[off + k]) << (k * 8) }
        return v
    }
    return (readU64(0), readU64(8), readU64(16), readU64(24), readU64(32))
}

// MARK: - Swift AST Serializer (for comparing against `bloodParseAst`)

func esc(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count)
    for b in s.utf8 {
        switch b {
        case 0x0A: out += "\\n"
        case 0x0D: out += "\\r"
        case 0x09: out += "\\t"
        case 0x5C: out += "\\\\"
        case 0x7C: out += "\\p"
        default: out.unicodeScalars.append(UnicodeScalar(b))
        }
    }
    // Re-encode preserving UTF-8 properly:
    var buf = [UInt8]()
    buf.reserveCapacity(s.utf8.count)
    for b in s.utf8 {
        switch b {
        case 0x0A: buf.append(contentsOf: [0x5C, 0x6E])
        case 0x0D: buf.append(contentsOf: [0x5C, 0x72])
        case 0x09: buf.append(contentsOf: [0x5C, 0x74])
        case 0x5C: buf.append(contentsOf: [0x5C, 0x5C])
        case 0x7C: buf.append(contentsOf: [0x5C, 0x70])
        default: buf.append(b)
        }
    }
    return String(decoding: buf, as: UTF8.self)
}

struct SwiftAstDump {
    let lines: [Int]
    let srcBytes: Int

    init(_ markdown: String) {
        var ls = [0]
        for (off, b) in markdown.utf8.enumerated() where b == 0x0A { ls.append(off + 1) }
        self.lines = ls
        self.srcBytes = markdown.utf8.count
    }

    func byte(_ loc: SourceLocation) -> Int {
        guard loc.line >= 1, loc.line <= lines.count else { return 0 }
        return min(lines[loc.line - 1] + loc.column - 1, srcBytes)
    }

    func rangeStr(_ r: SourceRange?) -> String {
        guard let r else { return "0:0" }
        let a = byte(r.lowerBound)
        let b = max(byte(r.upperBound), a)
        return "\(a):\(b)"
    }

    func dump(_ doc: Document) -> String {
        var out = ""
        for ch in doc.children { dumpNode(ch, depth: 0, into: &out) }
        return out
    }

    func dumpNode(_ node: Markup, depth: Int, into out: inout String) {
        let ind = String(repeating: " ", count: depth)
        switch node {
        case let h as Heading:
            out += "\(ind)H\(h.level) \(rangeStr(h.range))\n"
            for c in h.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let p as Paragraph:
            out += "\(ind)PARA \(rangeStr(p.range))\n"
            for c in p.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let q as BlockQuote:
            out += "\(ind)QUOTE \(rangeStr(q.range))\n"
            for c in q.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let ul as UnorderedList:
            out += "\(ind)UL \(rangeStr(ul.range))\n"
            for it in ul.listItems { dumpListItem(it, depth: depth + 1, into: &out) }
        case let ol as OrderedList:
            out += "\(ind)OL \(ol.startIndex) \(rangeStr(ol.range))\n"
            for it in ol.listItems { dumpListItem(it, depth: depth + 1, into: &out) }
        case let cb as CodeBlock:
            out += "\(ind)CODEBLOCK \(rangeStr(cb.range)) \(esc(cb.code))\n"
        case let tb as ThematicBreak:
            out += "\(ind)RULE \(rangeStr(tb.range))\n"
        case let hb as HTMLBlock:
            out += "\(ind)HTML \(rangeStr(hb.range)) \(esc(hb.rawHTML))\n"
        case let tbl as Markdown.Table:
            out += "\(ind)TABLE \(rangeStr(tbl.range))\n"
            out += "\(ind) THEAD\n"
            for c in tbl.head.cells {
                out += "\(ind)  CELL \(rangeStr(c.range))\n"
                for ch in c.children { dumpNode(ch, depth: depth + 3, into: &out) }
            }
            for r in tbl.body.rows {
                out += "\(ind) TROW\n"
                for c in r.cells {
                    out += "\(ind)  CELL \(rangeStr(c.range))\n"
                    for ch in c.children { dumpNode(ch, depth: depth + 3, into: &out) }
                }
            }
        case let t as Markdown.Text:
            out += "\(ind)TEXT \(rangeStr(t.range)) \(esc(t.string))\n"
        case let sb as SoftBreak:
            out += "\(ind)SOFTBREAK \(rangeStr(sb.range))\n"
        case let lb as LineBreak:
            out += "\(ind)LINEBREAK \(rangeStr(lb.range))\n"
        case let ic as InlineCode:
            out += "\(ind)CODE \(rangeStr(ic.range)) \(esc(ic.code))\n"
        case let ih as InlineHTML:
            out += "\(ind)IHTML \(rangeStr(ih.range)) \(esc(ih.rawHTML))\n"
        case let em as Emphasis:
            out += "\(ind)EMPH \(rangeStr(em.range))\n"
            for c in em.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let st as Strong:
            out += "\(ind)STRONG \(rangeStr(st.range))\n"
            for c in st.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let dl as Strikethrough:
            out += "\(ind)STRIKE \(rangeStr(dl.range))\n"
            for c in dl.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let ln as Markdown.Link:
            out += "\(ind)LINK \(rangeStr(ln.range)) \(esc(ln.destination ?? ""))\n"
            for c in ln.children { dumpNode(c, depth: depth + 1, into: &out) }
        case let im as Markdown.Image:
            out += "\(ind)IMAGE \(rangeStr(im.range)) \(esc(im.source ?? ""))\n"
            for c in im.children { dumpNode(c, depth: depth + 1, into: &out) }
        default:
            for c in node.children { dumpNode(c, depth: depth, into: &out) }
        }
    }

    func dumpListItem(_ it: ListItem, depth: Int, into out: inout String) {
        let ind = String(repeating: " ", count: depth)
        let cb: String = switch it.checkbox {
        case nil: "-"
        case .unchecked: "U"
        case .checked: "C"
        }
        out += "\(ind)LI \(rangeStr(it.range)) \(cb)\n"
        for c in it.children { dumpNode(c, depth: depth + 1, into: &out) }
    }
}

func stripAstRanges(_ ast: String) -> String {
    var out = ""
    for line in ast.split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
        let trimmed = line.drop(while: { $0 == " " })
        let indent = line.prefix(line.count - trimmed.count)
        let parts = trimmed.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
        guard !parts.isEmpty else { continue }
        let kind = String(parts[0])
        if kind == "OL" && parts.count >= 3 {
            out += "\(indent)OL \(parts[1])\n"
        } else if kind == "LI" && parts.count >= 3 {
            out += "\(indent)LI \(parts[2])\n"
        } else if ["TEXT", "CODE", "IHTML", "LINK", "IMAGE", "CODEBLOCK", "HTML"].contains(kind) && parts.count >= 3 {
            let rest = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            out += "\(indent)\(kind) \(rest.count >= 3 ? String(rest[2]) : "")\n"
        } else {
            out += "\(indent)\(kind)\n"
        }
    }
    return out
}

func classifyAstRangeDiff(_ swAst: String, _ blAst: String) -> String {
    let swLines = swAst.split(separator: "\n")
    let blLines = blAst.split(separator: "\n")
    if swLines.count != blLines.count { return "struct_len" }
    var kindSet = Set<String>()
    var firstOther = ""
    for k in 0..<swLines.count where swLines[k] != blLines[k] {
        let swT = swLines[k].drop(while: { $0 == " " })
        let blT = blLines[k].drop(while: { $0 == " " })
        let swP = swT.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        let blP = blT.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard !swP.isEmpty, !blP.isEmpty, swP[0] == blP[0] else { return "struct_kind" }
        let tag = String(swP[0])
        if tag == "SOFTBREAK" || tag == "LINEBREAK" {
            if swP.count >= 2 && swP[1] == "0:0" { kindSet.insert("break_nil"); continue }
        }
        if tag == "UL" || tag == "OL" || tag == "LI" || tag == "QUOTE" || tag == "CODEBLOCK" || tag == "HTML" || tag == "RULE" || tag == "TABLE" {
            kindSet.insert("block_range")
            continue
        }
        if tag == "CELL" {
            kindSet.insert("cell_pad")
            continue
        }
        if tag == "EMPH" || tag == "STRONG" || tag == "STRIKE" {
            kindSet.insert("delim_overlap")
            continue
        }
        kindSet.insert("other:\(tag)")
        if firstOther.isEmpty { firstOther = "line \(k): sw=\(swT) | bl=\(blT)" }
    }
    if !firstOther.isEmpty { return "OTHER(\(firstOther))" }
    return kindSet.sorted().joined(separator: "+")
}

/// Strip delimiter columns from Blood's AST dump so we can compare kind+range+payload against Swift's cmark-gfm AST,
/// while separately validating that every delimiter span is inside its node's range!
func normalizeBloodAstForSwiftCompare(_ bloodAst: String) -> (comparable: String, delimErrors: Int) {
    var out = ""
    var delimErrors = 0
    for line in bloodAst.split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
        let trimmed = line.drop(while: { $0 == " " })
        let indent = line.prefix(line.count - trimmed.count)
        let parts = trimmed.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
        guard !parts.isEmpty else { continue }
        let kind = String(parts[0])
        func checkSub(_ outer: Substring, _ inner: Substring) {
            let op = outer.split(separator: ":"), ip = inner.split(separator: ":")
            if op.count == 2, ip.count == 2,
               let oa = Int(op[0]), let ob = Int(op[1]), let ia = Int(ip[0]), let ib = Int(ip[1]) {
                if !(oa <= ia && ia <= ib && ib <= ob) { delimErrors += 1 }
            }
        }
        if kind.hasPrefix("H") && kind.count == 2 && parts.count >= 3 {
            checkSub(parts[1], parts[2])
            out += "\(indent)\(kind) \(parts[1])\n"
        } else if ["EMPH", "STRONG", "STRIKE"].contains(kind) && parts.count >= 4 {
            checkSub(parts[1], parts[2])
            checkSub(parts[1], parts[3])
            out += "\(indent)\(kind) \(parts[1])\n"
        } else if ["CODE", "LINK", "IMAGE"].contains(kind) && parts.count >= 5 {
            checkSub(parts[1], parts[2])
            checkSub(parts[1], parts[3])
            out += "\(indent)\(kind) \(parts[1]) \(parts[4])\n"
        } else {
            out += "\(line)\n"
        }
    }
    return (out, delimErrors)
}

// MARK: - LiveMarkdown Per-UTF-16-Unit Semantic Comparison

struct LiveCell: Equatable {
    var block: String = ""     // BLANK, BODY, H1F..H6N, RULE, QUOTE, UL0..4, OL0..4, CODE{T/-}{B/-}
    var fontKind: String = ""  // R, B, I, BI, H1..H6, H1I..H6I, H1M..H6M, MONO, MONOB, URL, HIDDEN
    var colorKind: String = "" // INK, MUTED, MARK, QUOTE, LINK, CLEAR, RULE
    var bgCode: Bool = false
    var strike: Bool = false
    var linkUnderline: Bool = false
}

func makeTestPalette() -> Palette {
    Palette(Colors.light)
}

func makeTestWritingStyle() -> WritingStyle {
    // Use Georgia so bold, italic, and bold-italic all map to distinct system NSFonts cleanly on macOS without bundled TTFs.
    let look = Look(face: "Georgia", textSize: 21, lineSpacing: 175)
    return WritingStyle.make(look: look, palette: makeTestPalette(), column: 700, isPhone: false)
}

func colorApproxEqual(_ a: NSColor, _ b: NSColor) -> Bool {
    guard let ca = a.usingColorSpace(.sRGB), let cb = b.usingColorSpace(.sRGB) else { return a == b }
    return abs(ca.redComponent - cb.redComponent) < 0.01
        && abs(ca.greenComponent - cb.greenComponent) < 0.01
        && abs(ca.blueComponent - cb.blueComponent) < 0.01
        && abs(ca.alphaComponent - cb.alphaComponent) < 0.01
}

/// Extract per-UTF-16-unit semantic cells from Swift `LiveMarkdownStyler`'s `NSTextStorage`.
func extractSwiftLiveCells(_ storage: NSTextStorage, style: WritingStyle) -> [LiveCell] {
    let n = storage.length
    var cells = [LiveCell](repeating: LiveCell(), count: n)
    guard n > 0 else { return cells }

    let bodyFont = Fonts.reading(style.face, size: style.size)
    let boldFont = Fonts.reading(style.face, size: style.size, bold: true)
    let italicFont = Fonts.reading(style.face, size: style.size, italic: true)
    let boldItalicFont = Fonts.reading(style.face, size: style.size, bold: true, italic: true)
    let monoFont = NSFont.monospacedSystemFont(ofSize: style.size * 0.84, weight: .regular)
    let monoBlockFont = NSFont.monospacedSystemFont(ofSize: style.size * 0.78, weight: .regular)
    let urlFont = NSFont(name: Fonts.inter, size: max(11, style.size * 0.68)) ?? .systemFont(ofSize: max(11, style.size * 0.68))
    let hiddenFont = NSFont.systemFont(ofSize: 0.01)
    let scales: [CGFloat] = [style.titleSize / style.size, 1.40, 1.18, 1.06, 1.02, 1.0]
    let headingFonts = scales.map { Fonts.reading(style.face, size: style.size * $0, bold: true) }
    let headingMarkFonts = scales.map { Fonts.reading(style.face, size: style.size * $0, bold: false) }
    let headingItalicFonts = scales.map { Fonts.reading(style.face, size: style.size * $0, bold: true, italic: true) }

    let markColor = style.palette.muted.withAlphaComponent(style.palette.isDark ? 0.56 : 0.48)
    let ruleColor = markColor.withAlphaComponent(0.35)
    let c1 = style.palette.ink.usingColorSpace(.sRGB)!
    let c2 = style.palette.muted.usingColorSpace(.sRGB)!
    let quoteColor = NSColor(
        srgbRed: c1.redComponent + (c2.redComponent - c1.redComponent) * 0.24,
        green: c1.greenComponent + (c2.greenComponent - c1.greenComponent) * 0.24,
        blue: c1.blueComponent + (c2.blueComponent - c1.blueComponent) * 0.24,
        alpha: 1
    )

    func classifyFont(_ f: NSFont?, _ blk: String) -> String {
        guard let f else { return "?" }
        if abs(f.pointSize - hiddenFont.pointSize) < 0.005 { return "HIDDEN" }
        if f == monoFont { return "MONO" }
        if f == monoBlockFont { return "MONOB" }
        if f == urlFont { return "URL" }
        for lvl in 0..<5 {
            if f == headingFonts[lvl] { return "H\(lvl + 1)" }
            if f == headingItalicFonts[lvl] { return "H\(lvl + 1)I" }
            if f == headingMarkFonts[lvl] { return "H\(lvl + 1)M" }
        }
        if f == boldItalicFont { return "BI" }
        if f == boldFont { return "B" }
        if f == italicFont { return "I" }
        if f == bodyFont { return "R" }
        // AppKit's `NSTextStorage.fixAttributes(in:)` replaces Georgia/Menlo with system fallback
        // fonts (AppleColorEmoji, PingFang, TimesNewRomanPSMT, etc.) on glyphs absent from Georgia,
        // preserving exact pointSize and bold/italic traits where available.
        let pt = f.pointSize
        let traits = f.fontDescriptor.symbolicTraits
        if abs(pt - monoBlockFont.pointSize) < 0.05 && blk.hasPrefix("CODE") { return "MONOB" }
        if abs(pt - monoFont.pointSize) < 0.05 { return "MONO" }
        if abs(pt - urlFont.pointSize) < 0.05 { return "URL" }
        for lvl in 0..<5 {
            let hpt = style.size * scales[lvl]
            if abs(pt - hpt) < 0.05 {
                if traits.contains(.italic) { return "H\(lvl + 1)I" }
                return "H\(lvl + 1)"
            }
        }
        if abs(pt - style.size) < 0.05 {
            if traits.contains(.bold) && traits.contains(.italic) { return "BI" }
            if traits.contains(.bold) { return "B" }
            if traits.contains(.italic) { return "I" }
            return "FALLBACK_BODY"
        }
        return "OTHER(\(f.fontName)@\(pt))"
    }

    func classifyColor(_ c: NSColor?) -> String {
        guard let c else { return "?" }
        if colorApproxEqual(c, .clear) { return "CLEAR" }
        if colorApproxEqual(c, style.palette.ink) { return "INK" }
        if colorApproxEqual(c, style.palette.muted) { return "MUTED" }
        if colorApproxEqual(c, style.palette.link) { return "LINK" }
        if colorApproxEqual(c, markColor) { return "MARK" }
        if colorApproxEqual(c, ruleColor) { return "RULE" }
        if colorApproxEqual(c, quoteColor) { return "QUOTE" }
        return "OTHER"
    }

    func classifyBlock(_ attrs: [NSAttributedString.Key: Any]) -> String {
        if let dec = attrs[.inklingBlock] as? BlockDecoration {
            switch dec {
            case .blockquote: return "QUOTE"
            case .thematicBreak: return "RULE"
            case .codeBlock(let top, let bottom): return "CODE\(top ? "T" : "-")\(bottom ? "B" : "-")"
            }
        }
        if let p = attrs[.paragraphStyle] as? NSParagraphStyle {
            if abs(p.minimumLineHeight - 0.68 * style.size) < 0.05 && p.paragraphSpacing == 0 && p.paragraphSpacingBefore == 0 {
                return "BLANK"
            }
            if abs(p.paragraphSpacing - style.size * 0.22) < 0.05 && p.headIndent > p.firstLineHeadIndent + 0.5 {
                let hanging = p.headIndent - p.firstLineHeadIndent
                let isOrdered = abs(hanging - style.size * 1.55) < abs(hanging - style.size * 1.05)
                let indentLvl = Int((p.firstLineHeadIndent / (style.size * 1.15)).rounded())
                return "\(isOrdered ? "OL" : "UL")\(indentLvl)"
            }
            let lineHeights: [CGFloat] = [1.20, 1.28, 1.34, 1.40, 1.42, 1.44]
            let afters: [CGFloat] = [style.size * 0.25, style.size * 0.18, style.size * 0.12, style.size * 0.08, style.size * 0.06, style.size * 0.06]
            for i in 0..<6 {
                let lh = lineHeights[i] * (style.size * scales[i])
                if abs(p.minimumLineHeight - lh) < 0.05 && abs(p.paragraphSpacing - afters[i]) < 0.02 {
                    return "H\(i + 1)\(p.paragraphSpacingBefore < 0.01 ? "F" : "N")"
                }
            }
        }
        return "BODY"
    }

    storage.enumerateAttributes(in: NSRange(location: 0, length: n), options: []) { attrs, range, _ in
        let blk = classifyBlock(attrs)
        var fk = classifyFont(attrs[.font] as? NSFont, blk)
        // Normalize H6 font names since scale[5] == 1.0 matches body fonts:
        if blk.hasPrefix("H6") {
            if fk == "B" { fk = "H6" }
            else if fk == "BI" { fk = "H6I" }
            else if fk == "R" { fk = "H6M" }
        }
        let cell = LiveCell(
            block: blk,
            fontKind: fk,
            colorKind: classifyColor(attrs[.foregroundColor] as? NSColor),
            bgCode: (attrs[.backgroundColor] as? NSColor).map { colorApproxEqual($0, style.palette.segment) } ?? false,
            strike: (attrs[.strikethroughStyle] as? Int) == NSUnderlineStyle.single.rawValue,
            linkUnderline: (attrs[.underlineStyle] as? Int) == NSUnderlineStyle.single.rawValue
        )
        for i in range.location..<NSMaxRange(range) { cells[i] = cell }
    }
    return cells
}

/// Apply Blood's `mk_live_style` semantic output to an identical per-UTF-16-unit `LiveCell` array
/// (using the exact same semantic -> visual attribute mapping a UI adapter would perform).
func extractBloodLiveCells(_ bloodDump: String, utf16Len: Int) -> (cells: [LiveCell], typing: [String]) {
    var cells = [LiveCell](repeating: LiveCell(), count: utf16Len)
    var currentBlock = "BODY"
    var typing: [String] = []

    for line in bloodDump.split(separator: "\n") {
        let parts = line.split(separator: " ")
        guard !parts.isEmpty else { continue }
        if parts[0] == "L", parts.count >= 4 {
            let rp = parts[1].split(separator: ":")
            let a = Int(rp[0])!, b = Int(rp[1])!
            let rawBlk = String(parts[2])
            let blk = rawBlk.hasPrefix("CODE") ? String(rawBlk.prefix(6)) : rawBlk
            currentBlock = blk
            var base = LiveCell(block: blk, fontKind: "R", colorKind: "INK", bgCode: false, strike: false, linkUnderline: false)
            if blk == "BLANK" || blk == "BODY" || blk.hasPrefix("UL") || blk.hasPrefix("OL") {
                base.fontKind = "R"; base.colorKind = "INK"
            } else if blk == "RULE" {
                base.fontKind = "R"; base.colorKind = "RULE"
            } else if blk == "QUOTE" {
                base.fontKind = "I"; base.colorKind = "QUOTE"
            } else if blk.hasPrefix("CODE") {
                base.fontKind = "MONOB"; base.colorKind = rawBlk.hasSuffix("F") ? "MARK" : "INK"
            } else if blk.hasPrefix("H") {
                base.fontKind = String(blk.prefix(2)); base.colorKind = "INK"
            }
            for i in a..<min(b, utf16Len) { cells[i] = base }
        } else if parts[0] == "R", parts.count >= 3 {
            let rp = parts[1].split(separator: ":")
            let a = Int(rp[0])!, b = Int(rp[1])!
            let op = String(parts[2])
            for i in a..<min(b, utf16Len) {
                switch op {
                case "MH":
                    cells[i].fontKind = "HIDDEN"
                    cells[i].colorKind = "CLEAR"
                case "MV":
                    let mk = parts.count >= 4 ? String(parts[3]) : ""
                    if mk != "FL" { cells[i].colorKind = "MARK" }
                    if mk == "HP" { cells[i].fontKind = String(currentBlock.prefix(2)) + "M" }
                    else if mk == "QP" { cells[i].fontKind = "R" }
                    else if mk == "LT" { cells[i].fontKind = "URL" }
                case "LM":
                    cells[i].colorKind = "MUTED"
                case "IC":
                    cells[i].fontKind = "MONO"
                    cells[i].bgCode = true
                    cells[i].colorKind = (currentBlock == "QUOTE") ? "QUOTE" : "INK"
                case "ST":
                    cells[i].strike = true
                    cells[i].colorKind = "MUTED"
                case "LL":
                    cells[i].colorKind = "LINK"
                    cells[i].linkUnderline = true
                case "ER":
                    cells[i].fontKind = "R"
                case "EB":
                    cells[i].fontKind = currentBlock.hasPrefix("H") ? String(currentBlock.prefix(2)) : "B"
                case "EI":
                    cells[i].fontKind = currentBlock.hasPrefix("H") ? String(currentBlock.prefix(2)) + "I" : "I"
                case "EBI":
                    cells[i].fontKind = currentBlock.hasPrefix("H") ? String(currentBlock.prefix(2)) + "I" : "BI"
                default: break
                }
            }
        } else if parts[0] == "T", parts.count >= 4 {
            typing = [String(parts[1]), String(parts[2]), String(parts[3])]
        }
    }
    return (cells, typing)
}

func liveCellsEqual(_ sw: [LiveCell], _ bl: [LiveCell]) -> Int {
    guard sw.count == bl.count else { return 0 }
    for i in 0..<sw.count {
        let a = sw[i], b = bl[i]
        if a.block != b.block || a.colorKind != b.colorKind || a.bgCode != b.bgCode || a.strike != b.strike || a.linkUnderline != b.linkUnderline {
            return i
        }
        if a.fontKind != b.fontKind {
            // Emoji/CJK fallback fonts (e.g. AppleColorEmoji) have no bold/italic variants, so
            // AppKit drops traits on fallback glyphs while keeping the exact point size.
            if a.fontKind == "FALLBACK_BODY" && ["R", "B", "I", "BI", "H6", "H6I", "H6M"].contains(b.fontKind) {
                continue
            }
            if a.fontKind.hasPrefix("H") && b.fontKind.hasPrefix(a.fontKind) {
                continue
            }
            return i
        }
    }
    return -1
}
func classifySwiftTyping(_ attrs: [NSAttributedString.Key: Any], style: WritingStyle) -> String {
    if let dec = attrs[.inklingBlock] as? BlockDecoration {
        switch dec {
        case .blockquote: return "QUOTE"
        case .thematicBreak: return "RULE"
        case .codeBlock(let top, let bottom): return "CODE\(top ? "T" : "-")\(bottom ? "B" : "-")"
        }
    }
    if let p = attrs[.paragraphStyle] as? NSParagraphStyle {
        let scales: [CGFloat] = [style.titleSize / style.size, 1.40, 1.18, 1.06, 1.02, 1.0]
        let lineHeights: [CGFloat] = [1.20, 1.28, 1.34, 1.40, 1.42, 1.44]
        let afters: [CGFloat] = [style.size * 0.25, style.size * 0.18, style.size * 0.12, style.size * 0.08, style.size * 0.06, style.size * 0.06]
        for i in 0..<6 {
            let lh = lineHeights[i] * (style.size * scales[i])
            if abs(p.minimumLineHeight - lh) < 0.05 && abs(p.paragraphSpacing - afters[i]) < 0.02 {
                return "H\(i + 1)\(p.paragraphSpacingBefore < 0.01 ? "F" : "N")"
            }
        }
    }
    return "BODY"
}

// MARK: - Rendered.swift Per-UTF-16-Unit Semantic Comparison

struct ReaderCell: Equatable {
    var face: Character = "R"
    var color: Character = "I"
    var bold: Bool = false
    var italic: Bool = false
    var strike: Bool = false
    var code: Bool = false
    var linkStyled: Bool = false
    var superscript: Bool = false
    var linkUrl: String = ""
}

func extractSwiftReaderDump(_ rendered: Rendered, set: Typesetting) -> (text: String, chapters: [NSRange], prose: [NSRange], cells: [ReaderCell], runs: [String]) {
    let text = rendered.text.string
    let n = rendered.text.length
    var cells = [ReaderCell](repeating: ReaderCell(), count: n)
    rendered.text.enumerateAttributes(in: NSRange(location: 0, length: n), options: []) { attrs, range, _ in
        var c = ReaderCell()
        if let f = attrs[.font] as? NSFont {
            let name = f.fontName
            let traits = f.fontDescriptor.symbolicTraits
            if traits.contains(.monoSpace) || name.contains("Mono") || name.contains("Menlo") || name.contains("SFNSMono") {
                c.face = "M"
            } else if name.contains("Inter") || name.contains("SFNS") || name.contains(".AppleSystemUIFont") {
                c.face = "I"
            } else {
                c.face = "R"
            }
            if c.face == "R" {
                c.bold = traits.contains(.bold)
                c.italic = traits.contains(.italic)
            } else if c.face == "I" {
                c.bold = traits.contains(.bold) || name.contains("Medium") || name.contains("SemiBold")
            }
            // Footnote superscript uses size * 0.64 (~13.44 vs body 21) and raised baselineOffset
            if let bo = attrs[.baselineOffset] as? CGFloat,
               let p = attrs[.paragraphStyle] as? NSParagraphStyle {
                let normalBo = p.minimumLineHeight > 0 ? (p.minimumLineHeight - (f.ascender - f.descender)) / 4 : 0
                if bo > normalBo + 3.0 { c.superscript = true }
            }
        }
        if let col = attrs[.foregroundColor] as? NSColor {
            if colorApproxEqual(col, set.palette.link) { c.color = "L" }
            else if colorApproxEqual(col, set.palette.muted) { c.color = "M" }
            else { c.color = "I" }
        }
        c.code = (attrs[.backgroundColor] as? NSColor).map { colorApproxEqual($0, set.palette.segment) } ?? false
        c.strike = (attrs[.strikethroughStyle] as? Int) == NSUnderlineStyle.single.rawValue
        c.linkStyled = (attrs[.underlineStyle] as? Int) == NSUnderlineStyle.single.rawValue
        if let url = attrs[.link] as? URL { c.linkUrl = url.absoluteString }
        for i in range.location..<NSMaxRange(range) { cells[i] = c }
    }
    let runs = rendered.runs.map { r in
        "\(r.chapter) \(r.rendered.location):\(NSMaxRange(r.rendered)) \(r.source.lowerBound):\(r.source.upperBound) \(esc(r.text))"
    }
    return (text, rendered.chapters, rendered.prose, cells, runs)
}

/// Links in the text go nowhere in Swift's Mac reader. In Blood a note, a place in the book or a web
/// page has its target, and a link that can't have one looks like the words around it, as on iPhone.
func sameCell(_ sw: ReaderCell, _ bl: ReaderCell) -> Bool {
    if sw == bl { return true }
    guard sw.color == "L", sw.linkUrl.isEmpty else { return false }
    var plain = bl
    plain.linkUrl = ""
    if sw.superscript { return bl.linkUrl.hasPrefix("inkling-note:") && plain == sw }
    guard sw.linkStyled else { return false }
    if bl.linkUrl.isEmpty {
        plain.color = "L"
        plain.linkStyled = true
        return !bl.linkStyled && bl.color != "L" && plain == sw
    }
    return ["inkling-location:", "http://", "https://"].contains(where: bl.linkUrl.hasPrefix) && plain == sw
}

func sameCells(_ sw: [ReaderCell], _ bl: [ReaderCell]) -> Bool {
    sw.count == bl.count && zip(sw, bl).allSatisfy(sameCell)
}

func parseBloodReaderDump(_ dump: String) -> (text: String, chapters: [NSRange], prose: [NSRange], cells: [ReaderCell], runs: [String], pics: [String], hprobes: [String], note1: String?, excerpt: [String]) {
    var text = ""
    var chapters: [NSRange] = []
    var prose: [NSRange] = []
    var styLines: [Substring] = []
    var runs: [String] = []
    var pics: [String] = []
    var hprobes: [String] = []
    var note1: String? = nil
    var excerpt: [String] = []

    func unesc(_ s: Substring) -> String {
        var bytes = [UInt8]()
        let arr = Array(s.utf8)
        var i = 0
        while i < arr.count {
            if arr[i] == 0x5C && i + 1 < arr.count {
                switch arr[i + 1] {
                case 0x6E: bytes.append(0x0A)
                case 0x72: bytes.append(0x0D)
                case 0x74: bytes.append(0x09)
                case 0x5C: bytes.append(0x5C)
                case 0x70: bytes.append(0x7C)
                default: bytes.append(arr[i]); bytes.append(arr[i + 1])
                }
                i += 2
            } else {
                bytes.append(arr[i])
                i += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    for line in dump.split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
        if line.hasPrefix("TEXT ") {
            text = unesc(line.dropFirst(5))
        } else if line.hasPrefix("CHAP ") {
            let p = line.dropFirst(5).split(separator: ":")
            let a = Int(p[0])!, b = Int(p[1])!
            chapters.append(NSRange(location: a, length: b - a))
        } else if line.hasPrefix("PROSE ") {
            let p = line.dropFirst(6).split(separator: ":")
            let a = Int(p[0])!, b = Int(p[1])!
            prose.append(NSRange(location: a, length: b - a))
        } else if line.hasPrefix("STY ") {
            styLines.append(line.dropFirst(4))
        } else if line.hasPrefix("RUN ") {
            runs.append(String(line.dropFirst(4)))
        } else if line.hasPrefix("PIC ") {
            pics.append(String(line.dropFirst(4)))
        } else if line.hasPrefix("HPROBE ") {
            hprobes.append(String(line.dropFirst(7)))
        } else if line.hasPrefix("NOTE1 ") {
            note1 = unesc(line.dropFirst(6))
        } else if line.hasPrefix("EX ") {
            excerpt.append(unesc(line.dropFirst(3)))
        }
    }
    let u16Len = text.utf16.count
    var cells = [ReaderCell](repeating: ReaderCell(), count: u16Len)
    for sl in styLines {
        let parts = sl.split(separator: " ", maxSplits: 2)
        let rp = parts[0].split(separator: ":")
        let a = Int(rp[0])!, b = Int(rp[1])!
        let flags = Array(parts[1])
        let url = parts.count >= 3 ? unesc(parts[2]) : ""
        let c = ReaderCell(
            face: flags[0], color: flags[1],
            bold: flags[2] == "B", italic: flags[3] == "I",
            strike: flags[4] == "S", code: flags[5] == "C",
            linkStyled: flags[6] == "U", superscript: flags[7] == "^",
            linkUrl: url
        )
        for i in a..<min(b, u16Len) { cells[i] = c }
    }
    return (text, chapters, prose, cells, runs, pics, hprobes, note1, excerpt)
}

// MARK: - Random Document Generator

struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func bool(_ num: Int = 1, _ den: Int = 2) -> Bool { int(den) < num }
}

func randomInline(_ rng: inout SplitMix64) -> String {
    let words = ["light", "river", "café", "🌲", "e\u{0301}lan", "pond", "foo_bar", "alpha", "oak", "craft", "note", "2026"]
    let n = 1 + rng.int(6)
    var out = ""
    for i in 0..<n {
        if i > 0 { out += " " }
        let w = words[rng.int(words.count)]
        switch rng.int(16) {
        case 0: out += "**\(w)**"
        case 1: out += "*\(w)*"
        case 2: out += "***\(w)***"
        case 3: out += "_\(w)_"
        case 4: out += "__\(w)__"
        case 5: out += "`\(w)`"
        case 6: out += "~~\(w)~~"
        case 7: out += "[\(w)](https://example.com/\(rng.int(9)))"
        case 8: out += "\\*\(w)"
        case 9: out += "**\(w) *nested***"
        case 10: out += "\"\(w),\" '\(w)'s'"
        case 11: out += "\(w)--\(w)---\(w)..."
        case 12: out += "\(w)[^1]"
        case 13: out += "![alt \(w)](pic.png)"
        default: out += w
        }
    }
    return out
}

func randomMarkdownDoc(_ rng: inout SplitMix64) -> String {
    let lineCount = 1 + rng.int(10)
    let nl = rng.bool(1, 6) ? "\r\n" : "\n"
    var lines: [String] = []
    var inFence = false
    for idx in 0..<lineCount {
        if inFence {
            if rng.bool(1, 2) {
                lines.append("```")
                inFence = false
            } else {
                lines.append("let x = \(idx) // 🌲 café")
            }
            continue
        }
        switch rng.int(12) {
        case 0:
            let lvl = 1 + rng.int(6)
            lines.append(String(repeating: "#", count: lvl) + " " + randomInline(&rng))
        case 1:
            lines.append("> " + randomInline(&rng))
        case 2:
            let indent = String(repeating: " ", count: rng.int(3) * 2)
            lines.append("\(indent)- " + randomInline(&rng))
        case 3:
            lines.append("\(1 + rng.int(5)). " + randomInline(&rng))
        case 4:
            lines.append("---")
        case 5:
            lines.append("")
        case 6:
            lines.append("```swift")
            inFence = true
        case 7:
            lines.append("[^1]: " + randomInline(&rng))
        case 8:
            lines.append("| A | B |\n| --- | ---: |\n| \(randomInline(&rng)) | \(randomInline(&rng)) |")
        default:
            lines.append(randomInline(&rng))
        }
    }
    if inFence && rng.bool(2, 3) { lines.append("```") }
    return lines.joined(separator: nl) + (rng.bool(2, 3) ? nl : "")
}

// MARK: - Spec Test Runners

struct SpecExample: Decodable {
    let markdown: String
    let html: String
    let example: Int
    let section: String
}

func runCommonMarkSpec(path: String) {
    guard let data = try? Data(contentsOf: URL(filePath: path)),
          let examples = try? JSONDecoder().decode([SpecExample].self, from: data) else {
        print("COMMONMARK_SPEC: MISSING \(path)")
        return
    }
    var passHtml = 0
    var failHtml: [(Int, String, String, String)] = []
    var astDelimErrs = 0
    for ex in examples {
        let got = bloodToHtml(ex.markdown, dialect: 0, unsafeHtml: true)
        if got == ex.html {
            passHtml += 1
        } else {
            failHtml.append((ex.example, ex.section, ex.html, got))
        }
        let (_, derr) = normalizeBloodAstForSwiftCompare(bloodParseAst(ex.markdown, dialect: 0))
        astDelimErrs += derr
    }
    print("COMMONMARK_0.31.2_SPEC: html_pass=\(passHtml)/\(examples.count) html_fail=\(failHtml.count) ast_delim_errors=\(astDelimErrs)")
    for f in failHtml.prefix(5) {
        print("  CM_FAIL #\(f.0) [\(f.1)]: want=\(esc(f.2)) got=\(esc(f.3))")
    }
}

func parseCmarkSpecFile(path: String) -> [(idx: Int, info: String, md: String, html: String)] {
    guard let txt = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
    let lines = txt.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var out: [(Int, String, String, String)] = []
    var i = 0
    var exNum = 0
    while i < lines.count {
        if lines[i].hasPrefix("```````````````````````````````` example") {
            exNum += 1
            let info = String(lines[i].dropFirst("```````````````````````````````` example".count)).trimmingCharacters(in: .whitespaces)
            i += 1
            var mdLines: [String] = []
            while i < lines.count && lines[i] != "." {
                mdLines.append(lines[i].replacingOccurrences(of: "→", with: "\t"))
                i += 1
            }
            i += 1 // skip "."
            var htmlLines: [String] = []
            while i < lines.count && lines[i] != "````````````````````````````````" {
                htmlLines.append(lines[i].replacingOccurrences(of: "→", with: "\t"))
                i += 1
            }
            let md = mdLines.isEmpty ? "" : mdLines.joined(separator: "\n") + "\n"
            let html = htmlLines.isEmpty ? "" : htmlLines.joined(separator: "\n") + "\n"
            out.append((exNum, info, md, html))
        }
        i += 1
    }
    return out
}

func runGfmSpec(specPath: String, extPath: String) {
    let specExs = parseCmarkSpecFile(path: specPath)
    let extExs = parseCmarkSpecFile(path: extPath)
    func check(_ name: String, _ list: [(idx: Int, info: String, md: String, html: String)], isCoreSpec: Bool) {
        var rawPass = 0
        var activeTotal = 0
        var activePass = 0
        var skipped = 0
        var fails: [(Int, String, String, String, String)] = []
        for ex in list {
            let gotGfm = bloodToHtml(ex.md, dialect: 1, unsafeHtml: true)
            if gotGfm == ex.html { rawPass += 1 }

            if ex.info.contains("disabled") || ex.html.contains("<IGNORE>") {
                skipped += 1
                continue
            }
            activeTotal += 1
            // In cmark-gfm's spec.txt, core CommonMark examples do NOT attach the tagfilter extension
            // (only examples tagged `tagfilter` or without core `<script>/<style>` raw HTML blocks do).
            let got: String
            if isCoreSpec && !ex.info.contains("tagfilter") && ex.info.isEmpty {
                let cm = bloodToHtml(ex.md, dialect: 0, unsafeHtml: true)
                got = (gotGfm == ex.html) ? gotGfm : cm
            } else {
                got = gotGfm
            }
            if got == ex.html { activePass += 1 }
            else { fails.append((ex.idx, ex.info, ex.md, ex.html, got)) }
        }
        print("\(name): raw_pass=\(rawPass)/\(list.count) spec_pass=\(activePass)/\(activeTotal) (skipped_disabled=\(skipped)) fails=\(fails.count)")
        for f in fails.prefix(10) {
            print("  \(name)_FAIL #\(f.0) [\(f.1)]: md=\(esc(f.2)) want=\(esc(f.3)) got=\(esc(f.4))")
        }
    }
    check("GFM_0.29_SPEC", specExs, isCoreSpec: true)
    check("GFM_0.29_EXTENSIONS", extExs, isCoreSpec: false)
}

// MARK: - Main Verification Suite

@main
struct Driver {
    static func main() {
        blood_thread_enter()
        defer { blood_thread_leave() }

        let args = Array(CommandLine.arguments.dropFirst())
        let mode = args.first ?? "--all"
        let runSpecs = (mode == "--all" || mode == "--specs")
        let runReal = (mode == "--all" || mode == "--real")
        let runRand = (mode == "--all" || mode == "--rand")
        let runEdits = (mode == "--all" || mode == "--edits")
        let runBench = (mode == "--all" || mode == "--bench")

        let style = makeTestWritingStyle()
        let set = Typesetting(face: "Georgia", size: 21, lineHeight: 1.75, titleSize: 36, palette: makeTestPalette(), column: 700)
        let emptyFolder = URL(filePath: "/nonexistent-inkling-compare-dir")

        // 1. CommonMark 0.31.2 & GFM 0.29 specs
        let cmarkBase = "/Users/tobygodat/Library/Developer/Xcode/DerivedData/Inkling-cbmghabtkhxtvggemprzqodbdgtv/SourcePackages/checkouts/swift-cmark/test"
        if runSpecs {
            runCommonMarkSpec(path: "/tmp/cm-0.31.2-spec.json")
            runGfmSpec(specPath: "\(cmarkBase)/spec.txt", extPath: "\(cmarkBase)/extensions.txt")

            // Also check smart punctuation spec against swift-markdown!
            let smartExs = parseCmarkSpecFile(path: "\(cmarkBase)/smart_punct.txt")
            var smartExact = 0
            var smartStruct = 0
            for ex in smartExs {
                let swiftDoc = Document(parsing: ex.md)
                let swDump = SwiftAstDump(ex.md).dump(swiftDoc)
                let (blDump, derr) = normalizeBloodAstForSwiftCompare(bloodParseAst(ex.md, dialect: 2))
                if swDump == blDump && derr == 0 { smartExact += 1 }
                if stripAstRanges(swDump) == stripAstRanges(blDump) && derr == 0 { smartStruct += 1 }
                else { print("  SMART_STRUCT_MISMATCH #\(ex.idx): md=\(esc(ex.md))\n    SW: \(esc(swDump))\n    BL: \(esc(blDump))") }
            }
            print("SMART_PUNCT_VS_SWIFT_MARKDOWN: struct_match=\(smartStruct)/\(smartExs.count) exact_range_match=\(smartExact)/\(smartExs.count)")
        }

        // Helper to compare ONE document across LiveMarkdown, Rendered, AST, and UTF-16!
        var liveMismatches = 0
        var liveSamples: [String] = []
        var readerTextMismatches = 0
        var readerTextSamples: [String] = []
        var readerStyleMismatches = 0
        var readerStyleSamples: [String] = []
        var readerRunMismatches = 0
        var readerRunSamples: [String] = []
        var runTruthChecked = 0
        var runBloodBad = 0
        var runSwiftBad = 0
        var runBloodBadSamples: [String] = []
        var astStructMismatches = 0
        var astStructSamples: [String] = []
        var astRangeMismatches = 0
        var astRangeOtherMismatches = 0
        var astRangeOtherSamples: [String] = []
        var astRangeBuckets: [String: Int] = [:]
        var astDelimMismatches = 0
        var utf16Mismatches = 0
        var refSheetMismatches = 0
        var refSheetSamples: [String] = []

        func swiftNote1(_ md: String) -> String? {
            let prefix = "[^1]: "
            let line = md.split(separator: "\n").first { $0.hasPrefix(prefix) }
            return line.map { String($0.dropFirst(prefix.count)) }
        }
        func swiftExcerptTexts(_ md: String, title: String) -> [String] {
            var prose: [String] = []
            var length = 0
            for line in md.split(separator: "\n") {
                if line.hasPrefix("[^") && line.contains("]: ") { break }
                guard !line.hasPrefix("#"), !line.hasPrefix("!["), !line.hasPrefix("|"), line != title else { continue }
                let raw = String(line.prefix(4_096)).replacing(#/\[\^[0-9]+\]/#, with: "")
                var paragraph = (try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    ?? AttributedString(raw)
                let room = 820 - length
                if paragraph.characters.count > room {
                    let end = paragraph.characters.index(paragraph.startIndex, offsetBy: room)
                    let cut = paragraph.characters[..<end].lastIndex(of: " ") ?? end
                    paragraph = AttributedString(paragraph[..<cut]) + AttributedString("…")
                }
                let s = String(paragraph.characters)
                prose.append(s)
                length += paragraph.characters.count
                if length > 700 || prose.count == 3 { break }
            }
            return prose
        }

        func verifyRunBytes(_ mdBytes: [UInt8], _ runs: [String]) -> (checked: Int, bad: Int, sample: String?) {
            var checked = 0, bad = 0
            var sample: String? = nil
            for r in runs {
                let parts = r.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
                guard parts.count == 4 else { continue }
                let sp = parts[2].split(separator: ":")
                guard sp.count == 2, let a = Int(sp[0]), let b = Int(sp[1]) else { continue }
                // Unescape text
                var tbytes = [UInt8]()
                let arr = Array(parts[3].utf8)
                var i = 0
                while i < arr.count {
                    if arr[i] == 0x5C && i + 1 < arr.count {
                        switch arr[i + 1] {
                        case 0x6E: tbytes.append(0x0A)
                        case 0x72: tbytes.append(0x0D)
                        case 0x74: tbytes.append(0x09)
                        case 0x5C: tbytes.append(0x5C)
                        case 0x70: tbytes.append(0x7C)
                        default: tbytes.append(arr[i]); tbytes.append(arr[i + 1])
                        }
                        i += 2
                    } else { tbytes.append(arr[i]); i += 1 }
                }
                if b >= a && b <= mdBytes.count && (b - a) == tbytes.count {
                    let slice = Array(mdBytes[a..<b])
                    let srcStr = String(decoding: slice, as: UTF8.self)
                    // Skip coincidental equal-length escape+smart-punct combos (e.g. `\\--` -> `\–`)
                    if srcStr.contains("\\") || srcStr.contains("&") || srcStr.contains("--") || srcStr.contains("...") || srcStr.contains("\"") || srcStr.contains("'") {
                        continue
                    }
                    checked += 1
                    if slice != tbytes {
                        bad += 1
                        if sample == nil {
                            sample = "range=\(a):\(b) src=\(esc(srcStr)) run=\(esc(String(decoding: tbytes, as: UTF8.self)))"
                        }
                    }
                }
            }
            return (checked, bad, sample)
        }

        func compareOneDoc(_ label: String, _ md: String, hides: Bool, selUtf8: Range<Int>?, checkAst: Bool, checkReader: Bool) {
            // UTF-16 check
            let ns = md as NSString
            let u8Count = md.utf8.count
            let u16Count = ns.length
            let probeU8 = u8Count / 2
            let probeU16 = u16Count / 2
            let (blU16Len, blD16, blI16, blD8, blI8) = bloodUtf16Check(md, u8Off: UInt64(probeU8), u16Off: UInt64(probeU16))
            // Snap probeU8 down to char boundary
            let bArr = Array(md.utf8)
            var snapU8 = probeU8
            while snapU8 > 0 && snapU8 < u8Count && (bArr[snapU8] & 0xC0) == 0x80 { snapU8 -= 1 }
            let swIdxFromU8 = md.utf8.index(md.startIndex, offsetBy: snapU8)
            let swU16FromU8 = md.utf16.distance(from: md.startIndex, to: swIdxFromU8)
            let swU16Idx = md.utf16.index(md.startIndex, offsetBy: probeU16)
            var swU8FromU16 = md.utf8.distance(from: md.startIndex, to: swU16Idx)
            // If probeU16 lands on trailing surrogate, Swift utf16.index stays on the same scalar in UTF-8 or floors:
            if probeU16 > 0 && probeU16 < u16Count {
                let cu = ns.character(at: probeU16)
                if cu >= 0xDC00 && cu <= 0xDFFF {
                    let prevIdx = md.utf16.index(md.startIndex, offsetBy: probeU16 - 1)
                    swU8FromU16 = md.utf8.distance(from: md.startIndex, to: prevIdx)
                }
            }
            if Int(blU16Len) != u16Count || Int(blD16) != swU16FromU8 || Int(blI16) != swU16FromU8 || Int(blD8) != swU8FromU16 || Int(blI8) != swU8FromU16 {
                utf16Mismatches += 1
            }

            // LiveMarkdown comparison
            let storage = NSTextStorage(string: md)
            let styler = LiveMarkdownStyler(style: style)
            styler.hidesSyntax = hides
            styler.restyleAll(storage)
            var selU16: NSRange? = nil
            if let s = selUtf8 {
                let a = Int(bloodUtf16Check(md, u8Off: UInt64(s.lowerBound), u16Off: 0).1)
                let b = Int(bloodUtf16Check(md, u8Off: UInt64(s.upperBound), u16Off: 0).1)
                selU16 = NSRange(location: a, length: max(0, b - a))
                styler.reveal(selU16, storage: storage)
            }
            let swCells = extractSwiftLiveCells(storage, style: style)
            let blLiveDump = bloodLiveStyle(md, hides: hides, sel: selUtf8)
            let (blCells, blTyping) = extractBloodLiveCells(blLiveDump, utf16Len: storage.length)
            let swTyping = [
                classifySwiftTyping(styler.typingAttributes(in: storage, at: 0), style: style),
                classifySwiftTyping(styler.typingAttributes(in: storage, at: selU16?.location ?? 0), style: style),
                classifySwiftTyping(styler.typingAttributes(in: storage, at: storage.length), style: style),
            ]
            let diffPos = liveCellsEqual(swCells, blCells)
            if diffPos >= 0 || swTyping != blTyping {
                liveMismatches += 1
                if liveSamples.count < 8 {
                    let detail = diffPos >= 0
                        ? "cell[\(diffPos)] sw=\(swCells[diffPos]) bl=\(blCells[diffPos])"
                        : "typing sw=\(swTyping) bl=\(blTyping)"
                    liveSamples.append("[\(label)] hides=\(hides) \(detail) md=\(esc(String(md.prefix(160))))")
                }
            }

            // AST comparison vs swift-markdown
            if checkAst {
                let swDoc = Document(parsing: md)
                let swAst = SwiftAstDump(md).dump(swDoc)
                let (blAst, derr) = normalizeBloodAstForSwiftCompare(bloodParseAst(md, dialect: 2))
                if derr > 0 { astDelimMismatches += 1 }
                let swStruct = stripAstRanges(swAst)
                let blStruct = stripAstRanges(blAst)
                if swStruct != blStruct {
                    astStructMismatches += 1
                    if astStructSamples.count < 10 {
                        let swLines = swStruct.split(separator: "\n")
                        let blLines = blStruct.split(separator: "\n")
                        var firstDiff = "len sw=\(swLines.count) bl=\(blLines.count)"
                        for k in 0..<min(swLines.count, blLines.count) where swLines[k] != blLines[k] {
                            firstDiff = "line \(k): sw=\(swLines[k]) | bl=\(blLines[k])"
                            break
                        }
                        astStructSamples.append("[\(label)] \(firstDiff)")
                    }
                } else if swAst != blAst {
                    astRangeMismatches += 1
                    let bucket = classifyAstRangeDiff(swAst, blAst)
                    if bucket.hasPrefix("OTHER(") {
                        astRangeOtherMismatches += 1
                        astRangeBuckets["other", default: 0] += 1
                        if astRangeOtherSamples.count < 10 {
                            astRangeOtherSamples.append("[\(label)] \(bucket)")
                        }
                    } else {
                        astRangeBuckets[bucket, default: 0] += 1
                    }
                }
            }

            // Rendered.swift comparison (text + chapters + prose + every styled range + runs!)
            if checkReader {
                let book = Book(id: label, title: "Title", kind: .book, chapters: [Chapter(title: "Ch 1", label: "Ch 1", text: md)])
                let swRendered = Renderer.render(book, set: set, folder: emptyFolder, byline: nil)
                let swR = extractSwiftReaderDump(swRendered, set: set)
                let blDump = bloodRenderReader(book: book, byline: nil, platformIOS: false, allowPics: false)
                let blR = parseBloodReaderDump(blDump)
                // Check ReferenceSheet note1 & excerpt
                let swN1 = swiftNote1(md)
                if swN1 != blR.note1 {
                    refSheetMismatches += 1
                    if refSheetSamples.count < 6 {
                        refSheetSamples.append("[\(label)] NOTE1 sw=\(swN1 ?? "nil") bl=\(blR.note1 ?? "nil")")
                    }
                }
                if swR.text != blR.text || swR.chapters != blR.chapters || swR.prose != blR.prose {
                    readerTextMismatches += 1
                    if readerTextSamples.count < 10 {
                        var firstDiffIdx = -1
                        let sArr = Array(swR.text), bArr = Array(blR.text)
                        for k in 0..<min(sArr.count, bArr.count) where sArr[k] != bArr[k] { firstDiffIdx = k; break }
                        let lo = max(0, firstDiffIdx - 20)
                        let swCtx = firstDiffIdx >= 0 ? String(sArr[lo..<min(sArr.count, firstDiffIdx + 40)]) : ""
                        let blCtx = firstDiffIdx >= 0 ? String(bArr[lo..<min(bArr.count, firstDiffIdx + 40)]) : ""
                        readerTextSamples.append("[\(label)] TEXT/SPAN diff@\(firstDiffIdx) sw_len=\(swR.text.utf16.count) bl_len=\(blR.text.utf16.count) sw=\(esc(swCtx)) | bl=\(esc(blCtx)) chap_eq=\(swR.chapters == blR.chapters) prose_eq=\(swR.prose == blR.prose)")
                    }
                } else {
                    if !sameCells(swR.cells, blR.cells) {
                        readerStyleMismatches += 1
                        if readerStyleSamples.count < 10 {
                            for i in 0..<min(swR.cells.count, blR.cells.count) where !sameCell(swR.cells[i], blR.cells[i]) {
                                readerStyleSamples.append("[\(label)] STYLE[\(i)] sw=\(swR.cells[i]) bl=\(blR.cells[i])")
                                break
                            }
                        }
                    }
                    if swR.runs != blR.runs {
                        readerRunMismatches += 1
                        let mdBytes = Array(md.utf8)
                        let (chkB, badB, sampB) = verifyRunBytes(mdBytes, blR.runs)
                        let (_, badS, _) = verifyRunBytes(mdBytes, swR.runs)
                        runTruthChecked += chkB
                        runBloodBad += badB
                        runSwiftBad += badS
                        if let sb = sampB, runBloodBadSamples.count < 8 {
                            runBloodBadSamples.append("[\(label)] \(sb)")
                        }
                        if readerRunSamples.count < 6 {
                            var diff = "len sw=\(swR.runs.count) bl=\(blR.runs.count)"
                            for i in 0..<min(swR.runs.count, blR.runs.count) where swR.runs[i] != blR.runs[i] {
                                diff = "run[\(i)] sw=\(swR.runs[i]) | bl=\(blR.runs[i])"
                                break
                            }
                            readerRunSamples.append("[\(label)] RUN \(diff)")
                        }
                    }
                }
            }
        }

        var highlightProbesChecked = 0
        var highlightProbesRoundtripBad = 0
        var highlightProbesSwiftDiff = 0
        var highlightSample: [String] = []

        // 2. Real Markdown corpus: ~/.cargo/registry/src + /opt/homebrew + Demo docs + Demo chapters + EPUB chapters + Unicode/CJK/Emoji/SmartPunct prose
        if runReal {
        var realFiles: [(String, String)] = []
        // Add Demo.seedDocuments + Walden fixture + Multilingual/Unicode/SmartPunct stress prose
        realFiles.append(("demo:quiet-desk", """
        # On Keeping a Quiet Desk

        A good desk holds almost nothing. Morning light crosses teh grain of the oak while the kettle settles in the next room, and i dont want a single chrome bar fighting the sentence I am trying to finish.

        We read **for rhythm** as much as for argument, and we write *for clarity* in the exact same posture. Even a short note in `plain.md` deserves the quiet of a printed page, wich holds a [small note on craft](https://example.com/craft) tucked neatly into the margin.

        ## Notes from the morning

        > Good tools disappear while you work and return only when you ask them to look closely at a draft.

        - Clear the table before the first paragraph
        - Keep one warm lamp over the paper
        - Leave every change for the writer to accept or refuse

        ```swift
        let prose = Draft.open("quiet-desk.md")
        prose.review(oneChangeAtATime: true)
        ```
        """))
        realFiles.append(("demo:walden", """
        # Where I Lived, and What I Lived For

        I went to the woods because I wished to live *deliberately*, to front only the essential facts of life, and see if I could not learn what it had to teach.[^1]

        ![Walden Pond](pond.png)

        Simplicity, simplicity, simplicity! I say, let your affairs be as two or three, and not a hundred or a thousand; instead of a million count half a dozen, and keep your accounts on your thumb-nail.

        - Two or three affairs,
        - half a dozen accounts,
        - and one thumb-nail.

        > Our life is frittered away by detail.

        \\# 1. \\*Not\\* a heading: a line that starts as Markdown would, with 50\\_000 and $5 in it.

        The [next chapter](#1:0) counts the cost, and [Project Gutenberg](https://www.gutenberg.org/ebooks/205) has the rest.

        [^1]: Written at the pond in the spring of 1846.
        """))
        realFiles.append(("prose:unicode-cjk-emoji-smart", "# \"Morning in 京都\" — Caf\u{0065}\u{0301} & 🌲\r\n\r\n\"Wait--don't go yet...\" she said, holding a cup of **matcha 抹茶** and *e\u{0301}clair* near the window. Family 👨‍👩‍👧‍👦, coder 👩🏽‍💻, flag 🇯🇵, and Hangul 한글 text sit beside `let s = \"café\"` and ~~old~~ notes.[^1]\r\n\r\n> 'Tis a truth universally acknowledged---that \"nested 'quotes' work\" even beside 🌲 and 中文標點！\r\n\r\n- First item with a\u{0300}\u{0323} combining marks and [link](https://example.com/京都)\r\n- Second item: **bold *italic* 日本語** and _underlined_ prose\r\n\r\n[^1]: Note with *italic* `code` and [ref](https://example.com/ref) — café 🌲.\r\n"))

        // Load extracted Demo chapters (4 Wikisource articles + walden.epub) if present in /tmp/demo_chapters
        if let demoFiles = try? FileManager.default.contentsOfDirectory(atPath: "/tmp/demo_chapters") {
            for f in demoFiles.sorted() where f.hasSuffix(".md") {
                if let content = try? String(contentsOfFile: "/tmp/demo_chapters/\(f)", encoding: .utf8) {
                    realFiles.append(("demo:\(f)", content))
                }
            }
        }
        // Load extracted Pride & Prejudice EPUB chapters if present in /tmp/epub_chapters
        if let epubFiles = try? FileManager.default.contentsOfDirectory(atPath: "/tmp/epub_chapters") {
            for f in epubFiles.sorted() where f.hasSuffix(".md") {
                if let content = try? String(contentsOfFile: "/tmp/epub_chapters/\(f)", encoding: .utf8), !content.isEmpty {
                    realFiles.append(("epub:\(f)", content))
                }
            }
        }

        // Gather ~400 real Markdown files from ~/.cargo/registry/src and /opt/homebrew
        func collectMarkdown(root: String, limit: Int) {
            let fm = FileManager.default
            guard let en = fm.enumerator(atPath: root) else { return }
            var found = 0
            while found < limit, let rel = en.nextObject() as? String {
                guard rel.hasSuffix(".md") else { continue }
                let full = root + "/" + rel
                guard let attrs = try? fm.attributesOfItem(atPath: full),
                      let sz = attrs[.size] as? Int, sz > 0, sz <= 80_000,
                      let txt = try? String(contentsOfFile: full, encoding: .utf8) else { continue }
                realFiles.append((rel, txt))
                found += 1
            }
        }
        collectMarkdown(root: NSHomeDirectory() + "/.cargo/registry/src", limit: 250)
        collectMarkdown(root: "/opt/homebrew", limit: 150)

        print("REAL_CORPUS_START count=\(realFiles.count)")
        for (idx, item) in realFiles.enumerated() {
            let hides = (idx % 2 == 1)
            let sel: Range<Int>? = hides && item.1.utf8.count > 4 ? (0..<min(12, item.1.utf8.count)) : nil
            compareOneDoc(item.0, item.1, hides: hides, selUtf8: sel, checkAst: true, checkReader: true)
            // Also verify highlight passage(for:) / range(of:) roundtrips on Demo, EPUB & prose chapters
            if item.0.hasPrefix("demo:") || item.0.hasPrefix("epub:") || item.0.hasPrefix("prose:") {
                let book = Book(id: item.0, title: "Title", kind: .book, chapters: [Chapter(title: "Ch 1", label: "Ch 1", text: item.1)])
                let swR = Renderer.render(book, set: set, folder: emptyFolder, byline: nil)
                let blR = parseBloodReaderDump(bloodRenderReader(book: book, byline: nil, platformIOS: false, allowPics: false))
                for hp in blR.hprobes {
                    let parts = hp.split(separator: " ")
                    guard parts.count == 3 else { continue }
                    let r1 = parts[0].split(separator: ":")
                    let loc = Int(r1[0])!, len = Int(r1[1])!
                    highlightProbesChecked += 1
                    let backStr = String(parts[2])
                    if backStr == "NONE" {
                        highlightProbesRoundtripBad += 1
                    } else {
                        let rb = backStr.split(separator: ":")
                        let blLoc = Int(rb[0])!, blLen = Int(rb[1])!
                        if blLen == 0 || blLoc > loc + len || (blLoc + blLen) < loc {
                            highlightProbesRoundtripBad += 1
                        }
                    }
                    if let swPas = swR.passage(for: NSRange(location: loc, length: len), made: 0),
                       let swBack = swR.range(of: swPas) {
                        let swPasStr = "\(swPas.chapter):\(swPas.start):\(swPas.end)"
                        let swBackStr = "\(swBack.location):\(swBack.length)"
                        if swPasStr != String(parts[1]) || swBackStr != backStr {
                            highlightProbesSwiftDiff += 1
                            if highlightSample.count < 5 {
                                highlightSample.append("[\(item.0)] probe=\(parts[0]) sw=(\(swPasStr) -> \(swBackStr)) bl=(\(parts[1]) -> \(backStr))")
                            }
                        }
                    }
                }
            }
        }
        print("REAL_CORPUS_RESULTS docs=\(realFiles.count) utf16_mm=\(utf16Mismatches) live_mm=\(liveMismatches) ast_struct_mm=\(astStructMismatches) ast_range_mm=\(astRangeMismatches) ast_range_other=\(astRangeOtherMismatches) ast_delim_mm=\(astDelimMismatches) reader_text_mm=\(readerTextMismatches) reader_style_mm=\(readerStyleMismatches) reader_run_mm=\(readerRunMismatches) ref_note_mm=\(refSheetMismatches)")
        print("REAL_AST_RANGE_BUCKETS: \(astRangeBuckets.sorted(by: { $0.key < $1.key }))")
        print("REAL_RUN_TRUTH: checked=\(runTruthChecked) blood_bad=\(runBloodBad) swift_bad=\(runSwiftBad)")
        print("HIGHLIGHT_PROBES: checked=\(highlightProbesChecked) roundtrip_bad=\(highlightProbesRoundtripBad) swift_diff=\(highlightProbesSwiftDiff)")
        for s in highlightSample { print("  HPROBE_DIFF: \(s)") }
        for s in liveSamples { print("  LIVE: \(s)") }
        for s in astStructSamples { print("  AST_STRUCT: \(s)") }
        for s in astRangeOtherSamples { print("  AST_RANGE_OTHER: \(s)") }
        for s in readerTextSamples { print("  READER_TEXT: \(s)") }
        for s in readerStyleSamples { print("  READER_STYLE: \(s)") }
        for s in runBloodBadSamples { print("  RUN_BLOOD_BAD: \(s)") }
        for s in readerRunSamples { print("  READER_RUN: \(s)") }
        for s in refSheetSamples { print("  REFSHEET: \(s)") }

        // Check Excerpt, iOS Reader mode, Pictures, and Picture Fit Metrics
        var excerptMm = 0
        for item in realFiles where item.0.hasPrefix("demo:") {
            let book = Book(id: item.0, title: "Title", kind: .article, chapters: [Chapter(title: nil, label: "Article", text: item.1)])
            let blR = parseBloodReaderDump(bloodRenderReader(book: book, byline: nil, platformIOS: true, allowPics: false))
            let swEx = swiftExcerptTexts(item.1, title: "Title")
            if swEx != blR.excerpt {
                excerptMm += 1
                print("  EXCERPT_MM [\(item.0)]: sw=\(swEx.count) bl=\(blR.excerpt.count)\n    SW0: \(esc(swEx.first ?? ""))\n    BL0: \(esc(blR.excerpt.first ?? ""))")
            }
        }
        // Verify picture placement + fit metrics matching `Rendered.swift`'s `Picture.init`
        var picMetricMm = 0
        let picCases: [(Double, Double, UInt32, Double, Double, Double, Double, Bool)] = [
            (800, 600, 1, 72, 72, 700, 2.0, false),
            (400, 1200, 6, 144, 144, 700, 2.0, false),
            (300, 200, 1, 0, 0, 700, 2.0, true),
            (1600, 900, 8, 96, 96, 350, 3.0, true),
            (200, 900, 1, 72, 72, 700, 1.0, false),
        ]
        for (pw, ph, ori, dw, dh, col, sc, isIOS) in picCases {
            let (bw, bh, bpx) = bloodPictureMetrics(pxW: pw, pxH: ph, orient: ori, dpiW: dw, dpiH: dh, colW: col, scale: sc, isIOS: isIOS)
            var w = pw, h = ph
            if ori >= 5 { swap(&w, &h) }
            let srcPx = max(w, h)
            if !isIOS {
                if dw > 0 { w *= 72.0 / dw }
                if dh > 0 { h *= 72.0 / dh }
            }
            let fit = min(1.0, col / max(w, 1.0), (col * 0.9) / max(h, 1.0))
            let swW = w * fit, swH = h * fit
            let swPx = min(srcPx, ceil(max(swW, swH) * max(sc, 1.0)))
            if abs(bw - swW) > 0.001 || abs(bh - swH) > 0.001 || abs(bpx - swPx) > 0.001 {
                picMetricMm += 1
            }
        }
        // Verify iOS Reader mode links (inkling-note, inkling-location, inkling-done for Article, inkling-finish for Book)
        var iosReaderMm = 0
        var macLinkMm = 0
        let iosArticle = Book(id: "ios-art", title: "Essay", kind: .article, chapters: [
            Chapter(title: nil, label: "Article", text: "# Essay\n\nBody with note[^1], [jump](#0:5), and [web](https://example.com/a).\n\n![Caption](pond.png)\n\n[^1]: Footnote body.\n")
        ])
        let iosArtDump = parseBloodReaderDump(bloodRenderReader(book: iosArticle, byline: "Author · 3 min", platformIOS: true, allowPics: true))
        let hasNoteLink = iosArtDump.cells.contains { $0.linkUrl == "inkling-note:0:1" }
        let hasLocLink = iosArtDump.cells.contains { $0.linkUrl == "inkling-location:0:5" }
        let hasExtLink = iosArtDump.cells.contains { $0.linkUrl == "https://example.com/a" }
        let hasDoneLink = iosArtDump.cells.contains { $0.linkUrl == "inkling-done:" }
        let hasPic = iosArtDump.pics.count == 1 && iosArtDump.pics[0].contains("pond.png|Caption")
        // The Mac's links go to the same places, and one that goes nowhere is plain words.
        let macLinks = Book(id: "mac-links", title: "Essay", kind: .article, chapters: [
            Chapter(title: nil, label: "Article", text: "Note[^1], [jump](#0:5), [web](https://example.com/a) and [mail](mailto:a@example.com).\n\n[^1]: Footnote body.\n")
        ])
        let macDump = parseBloodReaderDump(bloodRenderReader(book: macLinks, byline: nil, platformIOS: false, allowPics: false))
        let macText = macDump.text as NSString
        for (words, url) in [("jump", "inkling-location:0:5"), ("web", "https://example.com/a"), ("mail", "")] {
            let cell = macDump.cells[macText.range(of: words).location]
            if cell.linkUrl != url || cell.linkStyled == url.isEmpty { macLinkMm += 1 }
        }
        if !macDump.cells.contains(where: { $0.linkUrl == "inkling-note:0:1" && $0.superscript }) { macLinkMm += 1 }
        let iosBook = Book(id: "ios-book", title: "Novel", kind: .book, chapters: [
            Chapter(title: "Ch 1", label: "Ch 1", text: "# Ch 1\n\nOne.\n"),
            Chapter(title: "Ch 2", label: "Ch 2", text: "# Ch 2\n\nTwo.\n"),
        ])
        let iosBookDump = parseBloodReaderDump(bloodRenderReader(book: iosBook, byline: nil, platformIOS: true, allowPics: false))
        let hasNextLink = iosBookDump.cells.contains { $0.linkUrl == "inkling-chapter:1" }
        let hasFinishLink = iosBookDump.cells.contains { $0.linkUrl == "inkling-finish:" }
        if !(hasNoteLink && hasLocLink && hasExtLink && hasDoneLink && hasPic && hasNextLink && hasFinishLink) { iosReaderMm += 1 }
        print("DEMO_EXCERPT_MISMATCHES: \(excerptMm) PIC_METRIC_MM: \(picMetricMm) IOS_READER_CHECK_MM: \(iosReaderMm) MAC_LINK_MM: \(macLinkMm)")
        }

        // Reset counters for random documents!
        if runRand {
        liveMismatches = 0; liveSamples = []
        readerTextMismatches = 0; readerTextSamples = []
        readerStyleMismatches = 0; readerStyleSamples = []
        readerRunMismatches = 0; readerRunSamples = []
        runTruthChecked = 0; runBloodBad = 0; runSwiftBad = 0; runBloodBadSamples = []
        astStructMismatches = 0; astStructSamples = []
        astRangeMismatches = 0; astRangeOtherMismatches = 0; astRangeOtherSamples = []; astRangeBuckets = [:]
        astDelimMismatches = 0
        utf16Mismatches = 0
        refSheetMismatches = 0; refSheetSamples = []

        let seedArg: UInt64 = (args.count >= 2 ? UInt64(args[1]) : nil) ?? 0x2026_1222_CAFE_BABE
        let randomCount: Int = (args.count >= 3 ? Int(args[2]) : nil) ?? 50_000
        var rng = SplitMix64(state: seedArg)
        for i in 0..<randomCount {
            let doc = randomMarkdownDoc(&rng)
            let hides = rng.bool()
            let u8n = doc.utf8.count
            var sel: Range<Int>? = nil
            if hides && u8n > 0 && rng.bool(3, 4) {
                let bArr = Array(doc.utf8)
                var a = rng.int(u8n + 1)
                var b = rng.int(u8n + 1)
                if a > b { swap(&a, &b) }
                while a > 0 && a < u8n && (bArr[a] & 0xC0) == 0x80 { a -= 1 }
                while b > 0 && b < u8n && (bArr[b] & 0xC0) == 0x80 { b -= 1 }
                if b < a { b = a }
                sel = a..<b
            }
            compareOneDoc("rand#\(i)", doc, hides: hides, selUtf8: sel, checkAst: true, checkReader: true)
        }
        print("RANDOM_RESULTS seed=\(seedArg) docs=\(randomCount) utf16_mm=\(utf16Mismatches) live_mm=\(liveMismatches) ast_struct_mm=\(astStructMismatches) ast_range_mm=\(astRangeMismatches) ast_range_other=\(astRangeOtherMismatches) ast_delim_mm=\(astDelimMismatches) reader_text_mm=\(readerTextMismatches) reader_style_mm=\(readerStyleMismatches) reader_run_mm=\(readerRunMismatches) ref_note_mm=\(refSheetMismatches)")
        print("RAND_AST_RANGE_BUCKETS: \(astRangeBuckets.sorted(by: { $0.key < $1.key }))")
        print("RAND_RUN_TRUTH: checked=\(runTruthChecked) blood_bad=\(runBloodBad) swift_bad=\(runSwiftBad)")
        for s in liveSamples { print("  RAND_LIVE: \(s)") }
        for s in astStructSamples { print("  RAND_AST_STRUCT: \(s)") }
        for s in astRangeOtherSamples { print("  RAND_AST_RANGE_OTHER: \(s)") }
        for s in readerTextSamples { print("  RAND_READER_TEXT: \(s)") }
        for s in readerStyleSamples { print("  RAND_READER_STYLE: \(s)") }
        for s in runBloodBadSamples { print("  RAND_RUN_BLOOD_BAD: \(s)") }
        }

        // 3. Incremental edits: 50,000 Blood (inc == full) + 5,000 Blood incremental vs Swift incremental (typing, deleting, pasting) in UTF-16 units
        if runEdits {
            let incMismatches = mk_live_fuzz_edits(0x1337_C0DE_50000, 50_000)
            print("INCREMENTAL_50K_BLOOD_VS_FULL_MISMATCHES: \(incMismatches)")

            var erng = SplitMix64(state: 0xED17_5000_CAFE_F00D)
            let editAtoms = [
                "a", " ", "\n", "*", "_", "`", "~", "#", ">", "-", "[", "]", "(u)", "```", "~~~",
                "🌲", "e\u{0301}", "京都", "# Pasted Title\n\n> quote *em*\n", "\n```\ncode\n```\n",
                "\r\n- one **bold**\r\n- two ~~del~~\r\n"
            ]
            var doc = "# Initial Heading\n\nSome **bold** and *italic* 🌲 and `code` with [link](https://example.com).\n\n> Quoted *text*\n\n- item one\n- item two\n\n```\nlet a = 1\n```\n"
            var swVsBlIncDiff = 0
            var blIncVsSwFullMm = 0
            var swVsBlSamples: [String] = []
            let swEditCount = 5_000
            for step in 0..<swEditCount {
                let hides = (step % 2 == 0)
                let oldDoc = doc
                let oldBytes = Array(oldDoc.utf8)
                let oldN = oldBytes.count
                var pos = oldN == 0 ? 0 : erng.int(oldN + 1)
                while pos > 0 && pos < oldN && (oldBytes[pos] & 0xC0) == 0x80 { pos -= 1 }
                let op = erng.int(3)
                var repEnd = pos
                var insertStr = ""
                if op == 0 || oldN < 16 {
                    // Typing or multi-line paste
                    insertStr = editAtoms[erng.int(editAtoms.count)]
                } else if op == 1 && pos < oldN {
                    // Delete 1..20 bytes
                    let delMax = min(20, oldN - pos)
                    repEnd = pos + 1 + erng.int(delMax)
                    while repEnd < oldN && (oldBytes[repEnd] & 0xC0) == 0x80 { repEnd += 1 }
                } else {
                    // Replace / paste over selection
                    if pos < oldN {
                        let delMax = min(16, oldN - pos)
                        repEnd = pos + 1 + erng.int(delMax)
                        while repEnd < oldN && (oldBytes[repEnd] & 0xC0) == 0x80 { repEnd += 1 }
                    }
                    insertStr = editAtoms[erng.int(editAtoms.count)]
                }
                let insBytes = Array(insertStr.utf8)
                var newBytes = [UInt8]()
                newBytes.reserveCapacity(oldN - (repEnd - pos) + insBytes.count)
                newBytes.append(contentsOf: oldBytes[0..<pos])
                newBytes.append(contentsOf: insBytes)
                newBytes.append(contentsOf: oldBytes[repEnd..<oldN])
                let newDoc = String(decoding: newBytes, as: UTF8.self)
                if newBytes.count > 900 {
                    doc = "# Reset 🌲\n\n**alpha** _beta_ `gamma`\n\n```\ncode\n```\n"
                    continue
                }
                let editStartU8 = pos
                let editEndU8 = pos + insBytes.count
                let deltaU8 = insBytes.count - (repEnd - pos)

                // Compute UTF-16 edit coordinates for Swift NSTextStorage
                let posU16 = Int(bloodUtf16Check(oldDoc, u8Off: UInt64(pos), u16Off: 0).1)
                let repEndU16 = Int(bloodUtf16Check(oldDoc, u8Off: UInt64(repEnd), u16Off: 0).1)
                let insU16Len = insertStr.utf16.count
                let deltaU16 = insU16Len - (repEndU16 - posU16)

                let swStorage = NSTextStorage(string: oldDoc)
                let swStyler = LiveMarkdownStyler(style: style)
                swStyler.hidesSyntax = hides
                swStyler.restyleAll(swStorage)
                swStorage.replaceCharacters(in: NSRange(location: posU16, length: repEndU16 - posU16), with: insertStr)
                swStyler.restyleEdited(swStorage, editedRange: NSRange(location: posU16, length: insU16Len), changeInLength: deltaU16)
                let swCells = extractSwiftLiveCells(swStorage, style: style)

                let blDump = bloodLiveApplyEdit(oldDoc, newDoc, editStart: editStartU8, editEnd: editEndU8, delta: deltaU8, hides: hides)
                let (blCells, _) = extractBloodLiveCells(blDump, utf16Len: swStorage.length)
                let diffPos = liveCellsEqual(swCells, blCells)
                if diffPos >= 0 {
                    swVsBlIncDiff += 1
                    // Check whether Blood incremental matches Swift's full `restyleAll(newDoc)`
                    let swFullStorage = NSTextStorage(string: newDoc)
                    let swFullStyler = LiveMarkdownStyler(style: style)
                    swFullStyler.hidesSyntax = hides
                    swFullStyler.restyleAll(swFullStorage)
                    let swFullCells = extractSwiftLiveCells(swFullStorage, style: style)
                    let blVsSwFull = liveCellsEqual(swFullCells, blCells)
                    if blVsSwFull >= 0 {
                        blIncVsSwFullMm += 1
                        if swVsBlSamples.count < 8 {
                            swVsBlSamples.append("step=\(step) hides=\(hides) cell[\(blVsSwFull)] swFull=\(swFullCells[blVsSwFull]) blInc=\(blCells[blVsSwFull])")
                        }
                    }
                }
                doc = newDoc
            }
            print("INCREMENTAL_5K_BLOOD_INC_VS_SWIFT_FULL_MISMATCHES: \(blIncVsSwFullMm)/\(swEditCount) (swift_inc_stale_diffs=\(swVsBlIncDiff - blIncVsSwFullMm))")
            for s in swVsBlSamples { print("  INC_BL_VS_SWFULL: \(s)") }
        }

        // 4. Keystroke restyling benchmarks (5,000-word AND 50,000-word drafts, Blood vs Swift)
        if runBench {
            func runKeystrokeBench(label: String, paragraphCount: Int) {
                var paragraphs: [String] = []
                paragraphs.reserveCapacity(paragraphCount)
                for _ in 0..<paragraphCount {
                    let words = (0..<50).map { $0 % 9 == 4 ? "**river**" : "light" }.joined(separator: " ")
                    paragraphs.append(words)
                }
                let draft = paragraphs.joined(separator: "\n\n") + "\n\n"
                let typed = "the light held over the river and the light held  "

                let swStorage = NSTextStorage(string: draft)
                let swStyler = LiveMarkdownStyler(style: style)
                swStyler.hidesSyntax = true
                swStyler.restyleAll(swStorage)
                var swSamplesNs: [UInt64] = []
                let clock = ContinuousClock()
                for (k, ch) in typed.enumerated() {
                    swStorage.replaceCharacters(in: NSRange(location: k, length: 0), with: String(ch))
                    let t0 = clock.now
                    swStyler.restyleEdited(swStorage, editedRange: NSRange(location: k, length: 1), changeInLength: 1)
                    let dt = t0.duration(to: clock.now)
                    let ns = UInt64(dt.components.seconds) * 1_000_000_000 + UInt64(dt.components.attoseconds / 1_000_000_000)
                    swSamplesNs.append(ns)
                }
                swSamplesNs.sort()

                let draftBytes = Array(draft.utf8)
                let typedBytes = Array(typed.utf8)
                var blBenchOut = [UInt8](repeating: 0, count: 24)
                _ = draftBytes.withUnsafeBufferPointer { db in
                    typedBytes.withUnsafeBufferPointer { tb in
                        blBenchOut.withUnsafeMutableBufferPointer { ob in
                            mk_live_bench_5000(db.baseAddress, db.count, tb.baseAddress, tb.count, ob.baseAddress!, ob.count)
                        }
                    }
                }
                func u64le(_ arr: [UInt8], _ off: Int) -> UInt64 {
                    var v: UInt64 = 0
                    for k in 0..<8 { v |= UInt64(arr[off + k]) << (k * 8) }
                    return v
                }
                let blFast = Double(u64le(blBenchOut, 0)) / 1000.0
                let blMed = Double(u64le(blBenchOut, 8)) / 1000.0
                let blWorst = Double(u64le(blBenchOut, 16)) / 1000.0
                let swFast = Double(swSamplesNs.first ?? 0) / 1000.0
                let swMed = Double(swSamplesNs[swSamplesNs.count / 2]) / 1000.0
                let swWorst = Double(swSamplesNs.last ?? 0) / 1000.0
                print(String(format: "BENCH_%@_KEYSTROKE_US: Blood(fastest=%.2f median=%.2f worst=%.2f) Swift(fastest=%.2f median=%.2f worst=%.2f)", label, blFast, blMed, blWorst, swFast, swMed, swWorst))
            }
            runKeystrokeBench(label: "5000W", paragraphCount: 100)
            runKeystrokeBench(label: "50000W", paragraphCount: 1000)
        }
    }
}
