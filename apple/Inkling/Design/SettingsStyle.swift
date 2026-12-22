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
            .font(.inter(.body))
            .tint(Color(palette.ink))
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .contentMargins(.top, Space.near, for: .scrollContent)
            .listSectionSpacing(Space.group)
            .environment(\.defaultMinListRowHeight, Space.rowHeight)
            #endif
    }
}

/// The rows of one settings group. The Mac's grouped form draws a card round them; on iPhone they
/// sit on the page like a list's, from edge to edge, with only space between groups.
struct SettingsCard<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        content
            .listRowSeparatorTint(Color(palette.hairline))
        #else
        Group { content }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
            .listRowSeparator(.hidden)
        #endif
    }
}

extension View {
    /// On iPhone, room for a finger, and air between rows whose words take more than a line.
    func settingsRow() -> some View {
        #if os(iOS)
        modifier(SettingsRow())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct SettingsRow: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        // Words stacked in a row stay closer to each other than to the next row's.
        content.padding(.vertical, typeSize.isAccessibilitySize ? Space.row : Space.tight)
            .frame(minHeight: Space.rowHeight)
    }
}
#endif

extension DynamicTypeSize {
    /// Words beside the control that acts on them, or above it once they're too large to share a line.
    func pair<Content: View>(spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let layout = isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.tight)) : AnyLayout(HStackLayout(spacing: spacing))
        return layout { content() }
    }
}

#if os(iOS)
extension View {
    /// The symbol that starts a row. It stops growing before the words do and leaves them the room.
    func rowSymbol() -> some View {
        font(.inter(.body)).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: Space.group)
    }
}

/// The line between two groups of settings that have no names.
struct SettingsRule: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Divider().overlay(Color(palette.hairline)).padding(.vertical, Space.row)
    }
}

/// A settings row that opens a menu, with what is chosen at its end, or below when both won't fit.
func settingsMenu<Content: View>(_ title: String, value: String, palette: Palette, @ViewBuilder content: () -> Content) -> some View {
    Menu(content: content) {
        let name = Text(title).foregroundStyle(Color(palette.ink))
        let chosen = HStack(spacing: Space.near) {
            Text(value)
            Image(systemName: "chevron.up.chevron.down")
                .font(.inter(.small, weight: .medium))
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.near) {
                name
                Spacer(minLength: Space.near)
                chosen
            }
            VStack(alignment: .leading, spacing: 0) {
                name
                chosen
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.inter(.body))
        .foregroundStyle(Color(palette.muted))
        .settingsRow()
        .contentShape(.rect)
    }
    .accessibilityLabel(title)
    .accessibilityValue(value)
}
#endif

extension Palette {
    /// A settings field's placeholder in Muted: the system's is 1.7:1 on a Segment card.
    func prompt(_ words: String) -> Text {
        Text(words).foregroundStyle(Color(muted))
    }

    /// The name over a group of settings.
    func heading(_ words: String) -> some View {
        Text(words)
            #if os(iOS)
            .font(.inter(.small, weight: .semibold))
            .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: Space.tight, trailing: Space.page))
            .accessibilityAddTraits(.isHeader)
            #endif
            .foregroundStyle(Color(muted))
    }

    /// The words under a group, 6.0:1 on Ground; the system's grey is 3.4:1.
    func caption(_ words: String) -> some View {
        Text(words)
            #if os(iOS)
            .font(.inter(.small))
            .listRowInsets(EdgeInsets(top: Space.tight, leading: Space.page, bottom: 0, trailing: Space.page))
            #endif
            .foregroundStyle(Color(muted))
    }
}
