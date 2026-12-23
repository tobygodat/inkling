#if os(iOS)
import InklingCore
import SwiftUI

/// What else narrows the Inbox, under every one of its words.
struct InboxNarrowing: Equatable {
    var unread = false
    var short = false
    /// The sites chosen, in the order they were.
    var sources: [String] = []

    var isOn: Bool { self != InboxNarrowing() }

    func keeps(_ item: Item) -> Bool {
        (!unread || !(item.inProgress || item.isFinished))
            && (!short || item.minutes.map { $0 < 10 } ?? false)
            && (sources.isEmpty || item.source.map(sources.contains) ?? false)
    }

    mutating func toggle(_ source: String) {
        if let index = sources.firstIndex(of: source) { sources.remove(at: index) } else { sources.append(source) }
    }

    /// Where `items` are from, the most of them first, each with its site's icon.
    static func sources(of items: [Item]) -> [(name: String, icon: String?)] {
        var found: [String: (count: Int, icon: String?)] = [:]
        for item in items {
            guard let source = item.source else { continue }
            let before = found[source] ?? (0, nil)
            found[source] = (before.count + 1, before.icon ?? item.icon)
        }
        return found.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { ($0.key, $0.value.icon) }
    }
}

/// The Inbox's filters, from the bottom of the screen. The list changes behind them as they do.
struct InboxFilters: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette

    var body: some View {
        @Bindable var navigator = navigator
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.near) { kinds }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) { kinds }
                }
                .padding(.bottom, Space.row)
                Rectangle().fill(Color(palette.hairline)).frame(height: 0.5)
                    .padding(.bottom, Space.near)
                ForEach(InboxNarrowing.sources(of: shelf.inbox), id: \.name) { source in
                    let on = navigator.narrowing.sources.contains(source.name)
                    Button {
                        navigator.narrowing.toggle(source.name)
                    } label: {
                        HStack(spacing: Space.row) {
                            RowPicture(path: source.icon, letter: RowPicture.letter(of: source.name), side: 28)
                            Text(source.name)
                                .font(.inter(.body))
                                .foregroundStyle(Color(palette.ink))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark")
                                .symbol(.body, weight: .semibold, mac: 14)
                                .foregroundStyle(Color(palette.navigation))
                                .opacity(on ? 1 : 0)
                        }
                        .frame(minHeight: Space.rowHeight)
                        .contentShape(.rect)
                    }
                    .buttonStyle(InklingRowPressStyle())
                    .accessibilityLabel(source.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("filter-source-\(source.name)")
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.group)
            .padding(.bottom, Space.page)
            .animation(InklingMotion.touch, value: navigator.narrowing)
        }
        .selectionFeedback(trigger: navigator.narrowing)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(palette.ground))
        .accessibilityIdentifier("inbox-filters")
    }

    @ViewBuilder private var kinds: some View {
        @Bindable var navigator = navigator
        kind("Unread", on: $navigator.narrowing.unread, id: "filter-unread")
        kind("Under 10 min", on: $navigator.narrowing.short, id: "filter-short")
    }

    private func kind(_ title: String, on: Binding<Bool>, id: String) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(title)
                .font(.inter(.body, weight: .medium))
                .foregroundStyle(Color(on.wrappedValue ? palette.ground : palette.ink))
                .padding(.horizontal, Space.inset)
                .frame(minHeight: 44)
                .background(Color(on.wrappedValue ? palette.navigation : palette.segment), in: .capsule)
        }
        .buttonStyle(InklingPressStyle())
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// The filters that are on, each with a way to take it off.
struct ChosenFilters: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let narrowing = navigator.narrowing
        Group {
            if narrowing.isOn {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.near) {
                        if narrowing.unread { chip("Unread") { navigator.narrowing.unread = false } }
                        if narrowing.short { chip("Under 10 min") { navigator.narrowing.short = false } }
                        ForEach(narrowing.sources, id: \.self) { source in
                            chip(source) { navigator.narrowing.toggle(source) }
                        }
                    }
                    .padding(.horizontal, Space.page)
                }
                .scrollIndicators(.hidden)
                .padding(.top, Space.tight)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.place, value: narrowing)
    }

    private func chip(_ words: String, remove: @escaping () -> Void) -> some View {
        Chip(words: words, on: true, toggle: remove)
            .accessibilityLabel("Remove filter \(words)")
            .accessibilityIdentifier("filter-chip-\(words)")
    }
}
#endif
