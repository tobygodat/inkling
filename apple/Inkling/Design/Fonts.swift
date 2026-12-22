import InklingCore
import SwiftUI

nonisolated extension Fonts {
    /// A reading face at `size`: Source Serif 4 from the bundle, every other face from the system.
    static func reading(_ family: String, size: CGFloat, bold: Bool = false, italic: Bool = false) -> PlatformFont {
        if family == "Source Serif 4" {
            return PlatformFont(name: bold ? serifSemibold : (italic ? serifItalic : serif), size: size) ?? .systemFont(ofSize: size)
        }
        let plain = PlatformFontDescriptor(fontAttributes: [.family: family])
        #if os(macOS)
        var traits: NSFontDescriptor.SymbolicTraits = []
        if italic { traits.insert(.italic) }
        if bold { traits.insert(.bold) }
        return PlatformFont(descriptor: plain.withSymbolicTraits(traits), size: size) ?? PlatformFont(name: serif, size: size) ?? .systemFont(ofSize: size)
        #else
        var traits: UIFontDescriptor.SymbolicTraits = []
        if italic { traits.insert(.traitItalic) }
        if bold { traits.insert(.traitBold) }
        return PlatformFont(descriptor: plain.withSymbolicTraits(traits) ?? plain, size: size)
        #endif
    }
}

extension Look {
    /// Scale only the runtime copy. Keep the stepper and saved preference in
    /// base units so changing papers or reflowing text never compounds the scale.
    func scaled(for typeSize: DynamicTypeSize) -> Look {
        #if os(iOS)
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: CGFloat(textSize), compatibleWith: traits)
        var look = self
        look.textSize = UInt16(size.rounded())
        return look
        #else
        return self
        #endif
    }
}

/// A saved Look uses Mac units. Both page renderers and the Appearance panel
/// resolve those units here so the readouts always describe the current device.
nonisolated struct PageTypography {
    #if os(iOS)
    static let onPhone = true
    #else
    static let onPhone = false
    #endif

    let size: CGFloat
    let lineHeight: CGFloat
    let titleSize: CGFloat

    init(_ look: Look, isPhone: Bool = PageTypography.onPhone) {
        size = CGFloat(look.textSize) * (isPhone ? 19.0 / 21.0 : 1)
        lineHeight = CGFloat(look.lineSpacing) / 100 * (isPhone ? 1.65 / 1.75 : 1)
        titleSize = (isPhone ? 28 : 36) * CGFloat(look.textSize) / 21
    }

    var sizeLabel: String { Double(size).formatted(.number.precision(.fractionLength(0...1))) }
    var lineHeightLabel: String { Double(lineHeight).formatted(.number.precision(.fractionLength(2))) }
}
