import InklingCore
import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
#else
import UIKit
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
#endif

/// The iPhone accents resolve alongside the text and diff colors from Looks.colors.
nonisolated struct Palette: Equatable {
    let ground: PlatformColor
    let surface: PlatformColor
    let ink: PlatformColor
    let muted: PlatformColor
    let hairline: PlatformColor
    let segment: PlatformColor
    let link: PlatformColor
    let selection: PlatformColor
    let highlight: PlatformColor
    let addedText: PlatformColor
    let addedFill: PlatformColor
    let addedLine: PlatformColor
    let addedCount: PlatformColor
    let removedText: PlatformColor
    let removedFill: PlatformColor
    let removedLine: PlatformColor
    let isDark: Bool
    #if os(iOS)
    let navigation: PlatformColor
    let progress: PlatformColor
    let ask: PlatformColor
    #else
    var navigation: PlatformColor { ink }
    var progress: PlatformColor { ink }
    var ask: PlatformColor { ink }
    #endif

    init(_ c: Colors) {
        func color(_ hex: UInt32) -> PlatformColor {
            PlatformColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        ground = color(c.ground)
        surface = color(c.surface)
        ink = color(c.ink)
        muted = color(c.muted)
        hairline = color(c.hairline)
        segment = color(c.segment)
        link = color(c.link)
        selection = color(c.selection)
        highlight = color(c.highlight)
        addedText = color(c.addedText)
        addedFill = color(c.addedFill)
        addedLine = color(c.addedLine)
        addedCount = color(c.addedCount)
        removedText = color(c.removedText)
        removedFill = color(c.removedFill)
        removedLine = color(c.removedLine)
        let r = Double((c.ground >> 16) & 0xFF), g = Double((c.ground >> 8) & 0xFF), b = Double(c.ground & 0xFF)
        isDark = (0.299 * r + 0.587 * g + 0.114 * b) < 128
        #if os(iOS)
        // The paper may be light in Dark Mode or dark in Light Mode.
        navigation = color(isDark ? 0x91BFF7 : 0x255C95)
        progress = color(isDark ? 0xF2B660 : 0x905700)
        ask = color(isDark ? 0xC2ABFF : 0x654BA3)
        #endif
    }
}

extension Color {
    init(_ platform: PlatformColor) {
        #if os(macOS)
        self.init(nsColor: platform)
        #else
        self.init(uiColor: platform)
        #endif
    }
}

/// Light and Dark for the app's own screens, which follow the system's appearance.
struct Chrome {
    let light: Palette
    let dark: Palette

    init(_ looks: Looks) {
        light = Palette(looks.colors(tone: .light))
        dark = Palette(looks.colors(tone: .dark))
    }

    func palette(_ scheme: ColorScheme) -> Palette { scheme == .dark ? dark : light }
}

private struct ChromeKey: EnvironmentKey {
    /// Light, as core makes it from a folder with no settings. Every screen is given its own.
    static let defaultValue = Palette.lightFallback
}

extension Palette {
    static let lightFallback = Palette(Looks.open(data: NSTemporaryDirectory()).colors(tone: .light))
    static let darkFallback = Palette(Looks.open(data: NSTemporaryDirectory()).colors(tone: .dark))

    #if os(iOS)
    /// UIKit lightens its off track over lighter backgrounds. Mix the same
    /// bright ink with each paper so Dusk and Night stay distinguishable.
    var switchTint: Color {
        guard isDark else { return Color(ink) }
        return Color(Self.darkFallback.ink).mix(with: Color(ground), by: 0.14)
    }
    #endif
}

extension EnvironmentValues {
    /// The palette of the screen on show, for the system's light or dark appearance.
    var palette: Palette {
        get { self[ChromeKey.self] }
        set { self[ChromeKey.self] = newValue }
    }
}
