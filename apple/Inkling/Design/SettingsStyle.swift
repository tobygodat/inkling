import SwiftUI

extension View {
    /// A settings form on the app's palette, on the Mac and on iPhone: the page on Ground, each
    /// group a `SettingsCard`, and secondary words in Muted, which reads at 4.5:1 on both.
    /// On macOS, omitting `.tint(Color(palette.ink))` keeps default push buttons legible instead
    /// of dark-on-charcoal; on iOS, `.tint(Color(palette.ink))` keeps controls on-palette.
    func settingsForm(_ palette: Palette) -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Color(palette.ground).ignoresSafeArea())
            .foregroundStyle(Color(palette.ink), Color(palette.muted), Color(palette.muted))
            #if os(iOS)
            .tint(Color(palette.ink))
            #endif
    }
}

/// The rows of one settings group as a Segment card with a crisp hairline edge matching Profile's
/// Bento cards. Forms have no section background, so each row draws its part of the border: the
/// sides, plus the top on the first row and the bottom on the last, leaving Hairline separators
/// between rows. The Mac's grouped form draws its own cards and ignores row backgrounds, so there
/// the rows pass through unchanged (TOB-578).
struct SettingsCard<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        content
            .listRowSeparatorTint(Color(palette.hairline))
        #else
        Group(subviews: content) { rows in
            ForEach(rows) { row in
                row.listRowBackground(edge(top: row.id == rows.first?.id, bottom: row.id == rows.last?.id))
            }
        }
        .listRowSeparatorTint(Color(palette.hairline))
        #endif
    }

    #if !os(macOS)
    private func edge(top: Bool, bottom: Bool) -> some View {
        // Match iOS 26 grouped Form cell concentric corners so row clipping never shears the stroke.
        let radius: CGFloat = 26
        let border = Color(palette.muted).opacity(palette.isDark ? 0.42 : 0.36)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top ? radius : 0,
            bottomLeadingRadius: bottom ? radius : 0,
            bottomTrailingRadius: bottom ? radius : 0,
            topTrailingRadius: top ? radius : 0,
            style: .continuous
        )
        return shape.fill(Color(palette.segment))
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .padding(.top, top ? 0 : -1)
            .padding(.bottom, bottom ? 0 : -1)
            .clipped()
    }
    #endif
}

extension Palette {
    /// A settings field's placeholder in Muted: the system's is 1.7:1 on a Segment card.
    func prompt(_ words: String) -> Text {
        Text(words).foregroundStyle(Color(muted))
    }

    /// A settings header or footer in Muted, 6.0:1 on Ground; the system's grey is 3.4:1.
    func caption(_ words: String) -> Text {
        Text(words).foregroundStyle(Color(muted))
    }
}
