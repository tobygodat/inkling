import CoreText
import SwiftUI

/// Source Serif 4 for reading and titles, Inter for the interface, both bundled.
nonisolated enum Fonts {
    static let serif = "SourceSerif4-Regular"
    static let serifItalic = "SourceSerif4-It"
    static let serifSemibold = "SourceSerif4-Semibold"
    static let inter = "Inter-Regular"
    static let interMedium = "Inter-Medium"
    static let interSemibold = "Inter-SemiBold"

    private static let registered: Void = {
        guard let folder = Bundle.inkling.url(forResource: "fonts", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let fonts = files.filter { $0.pathExtension == "ttf" }
        CTFontManagerRegisterFontURLs(fonts as CFArray, .process, true, nil)
    }()

    static func register() {
        _ = registered
    }
}

/// The sizes words are set in on iPhone, by what the words are. A symbol takes the font of the
/// words beside it, so both grow together.
nonisolated enum TypeSize: CGFloat {
    /// The name of a page, a book or an article, at its head.
    case page = 28
    /// A section, or a row that is a title.
    case title = 19
    /// Words to read: a quote, an excerpt, a note.
    case reading = 17
    /// Rows, buttons, fields and messages.
    case body = 15
    /// What sits under or beside those: a time, a source, the name of a group.
    case small = 12.5
    /// Names under symbols.
    case caption = 10.5

    var style: Font.TextStyle {
        switch self {
        case .page: .title
        case .title: .title3
        case .reading, .body: .body
        case .small: .footnote
        case .caption: .caption2
        }
    }
}

extension Font {
    /// Source Serif 4. Titles are semibold unless told otherwise. `mac` is the Mac's own size
    /// where its denser window has one.
    static func serif(_ size: TypeSize, weight: Font.Weight? = nil, mac: CGFloat? = nil) -> Font {
        let title = size == .page || size == .title
        return .serif(points(size, mac: mac), weight: weight ?? (title ? .semibold : .regular), relativeTo: size.style)
    }

    /// Inter, with the Mac's own size as in `serif`.
    static func inter(_ size: TypeSize, weight: Font.Weight = .regular, mac: CGFloat? = nil) -> Font {
        .inter(points(size, mac: mac), weight: weight, relativeTo: size.style)
    }

    private static func points(_ size: TypeSize, mac: CGFloat?) -> CGFloat {
        #if os(macOS)
        mac ?? size.rawValue
        #else
        size.rawValue
        #endif
    }

    /// Source Serif 4, scaled with Dynamic Type from `style`.
    static func serif(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight == .regular ? Fonts.serif : Fonts.serifSemibold, size: size, relativeTo: style)
    }

    /// Inter, scaled with Dynamic Type from `style`.
    static func inter(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        let name = switch weight {
        case .medium: Fonts.interMedium
        case .semibold, .bold: Fonts.interSemibold
        default: Fonts.inter
        }
        return .custom(name, size: size, relativeTo: style)
    }
}

extension View {
    /// A symbol at the size of the words it goes with. It stops growing before they do, so it stays
    /// inside its circle. `mac` is the Mac's own size.
    func symbol(_ size: TypeSize, weight: Font.Weight = .regular, mac: CGFloat) -> some View {
        #if os(macOS)
        font(.system(size: mac, weight: weight))
        #else
        font(.inter(size, weight: weight)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        #endif
    }
}
