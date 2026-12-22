#if os(iOS)
import InklingCore
import SwiftUI

extension SourceKind {
    var symbol: String {
        switch self {
        case .readwise: "books.vertical"
        case .notion: "tablecells"
        case .raindrop: "drop"
        case .bookmarks: "bookmark"
        case .rss: "dot.radiowaves.left.and.right"
        case .substack: "newspaper"
        case .lessWrong: "lightbulb"
        case .files: "folder"
        case .share: "square.and.arrow.up"
        case .newsletters: "envelope"
        case .feeds: "tray.full"
        }
    }
}

struct SourceSheet: Identifiable {
    let kind: SourceKind
    var id: String { kind.rawValue }
}

struct SourcesView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @State private var setup: SourceSheet?
    @State private var routes = false
    private var sources: Sources { shelf.sources }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let problem = sources.problem {
                    Text(problem).font(.inter(14, relativeTo: .subheadline)).padding(.vertical, 12)
                }
                if !sources.catalog.connections.isEmpty || sources.markCount > 0 {
                    header("Your sources")
                    ForEach(sources.catalog.connections) { source in
                        NavigationLink(value: PhoneRoute.sourceItems(source.id)) {
                            SourceLine(title: source.name, symbol: source.kind.symbol, detail: detail(source),
                                       working: sources.working == source.id)
                        }
                        .accessibilityIdentifier("source-open-\(source.kind.rawValue)")
                        rule
                    }
                    ImportedHighlightLink(inline: true)
                }
                header("Import")
                ForEach([SourceKind.readwise, .notion, .raindrop, .bookmarks, .files], id: \.self) { kind in
                    if !kind.needsToken || sources.connection(kind.rawValue) == nil {
                        action(kind)
                    }
                }
                header("Follow")
                ForEach([SourceKind.lessWrong, .substack, .rss, .newsletters], id: \.self) { kind in action(kind) }
                Button { routes = true } label: {
                    SourceLine(title: "Where saves go", symbol: "tray.and.arrow.down")
                }
                .accessibilityIdentifier("sources-routing")
                .padding(.top, 14)
            }
            .buttonStyle(InklingRowPressStyle())
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(Color(palette.ground))
        .foregroundStyle(Color(palette.ink))
        .refreshable { await sources.refresh() }
        .toolbar {
            if sources.working != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Stop") { sources.stop() }.accessibilityIdentifier("sources-stop")
                }
            } else if sources.catalog.connections.contains(where: { $0.kind.refreshable }) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Refresh sources", systemImage: "arrow.clockwise") { Task { await sources.refresh() } }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("sources-refresh")
                }
            }
        }
        .sheet(item: $setup) { sheet in
            SourceSetup(kind: sheet.kind).environment(\.palette, palette)
        }
        .sheet(isPresented: $routes) {
            FilingSettings().environment(\.palette, palette)
        }
    }

    private var rule: some View { Divider().overlay(Color(palette.hairline)).padding(.leading, 38) }

    private func detail(_ source: SourceConnection) -> String {
        if source.id == sources.working { return sources.status }
        if let problem = source.problem { return problem }
        let count = sources.catalog.items(for: source.id).count
        let amount = count == 1 ? "1 item" : "\(count) items"
        guard let date = source.lastCheck else { return amount }
        let added = source.lastAdded > 0 ? " · \(source.lastAdded) new" : ""
        return amount + added + " · " + date.formatted(.relative(presentation: .named))
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.inter(13, weight: .semibold, relativeTo: .subheadline))
            .foregroundStyle(Color(palette.muted))
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 17)
            .padding(.bottom, 4)
    }

    @ViewBuilder private func action(_ kind: SourceKind) -> some View {
        Button {
            if kind == .files { navigator.addingBook = true }
            else { setup = SourceSheet(kind: kind) }
        } label: {
            SourceLine(title: kind.title, symbol: kind.symbol)
        }
        .accessibilityIdentifier("source-add-\(kind.rawValue)")
        .disabled(sources.busy && kind != .files)
        rule
    }
}

struct SourceLine: View {
    @Environment(\.palette) private var palette
    let title: String
    let symbol: String
    var detail = ""
    var working = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(Color(palette.navigation))
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.inter(16, weight: .medium, relativeTo: .body))
                if !detail.isEmpty {
                    Text(detail)
                        .font(.inter(13, relativeTo: .footnote))
                        .foregroundStyle(Color(palette.muted))
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if working { ProgressView().controlSize(.small) }
            Image(systemName: "chevron.right")
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(Color(palette.muted))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color(palette.ink))
        .padding(.vertical, detail.isEmpty ? 4 : 10)
        .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
        .contentShape(.rect)
    }
}

struct DestinationPicker: View {
    let label: String
    @Binding var selection: SourceDestination
    var automatic = true

    var body: some View {
        Picker(label, selection: $selection) {
            if automatic { Text("By type").tag(SourceDestination.automatic) }
            Text("Inbox").tag(SourceDestination.inbox)
            Text("Library").tag(SourceDestination.library)
        }
        .frame(minHeight: 46)
        .accessibilityIdentifier("source-destination")
    }
}

/// Keep the explanation below the last row visible when a settings sheet opens.
struct SourceFormDetents: ViewModifier {
    var shortForm = false
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var formHeight: CGFloat = 496

    func body(content: Content) -> some View {
        let first: PresentationDetent = shortForm && textSize <= .large ? .medium : .height(max(476, formHeight))
        content.presentationDetents(textSize.isAccessibilitySize ? [.large] : [first, .large])
    }
}

private struct FilingSettings: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                SwiftUI.Section {
                    route(.share)
                    route(.files)
                    route(.newsletters)
                    route(.feeds)
                } footer: {
                    Text("Feed and newsletter changes also move past issues on this iPhone. Other changes apply to new saves.")
                        .accessibilityIdentifier("routing-explanation")
                }
                .listRowBackground(Color(palette.surface))
            }
            .scrollContentBackground(.hidden)
            .background(Color(palette.ground))
            .font(.inter(16, relativeTo: .body))
            .navigationTitle("Where saves go")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Color(palette.navigation))
        .modifier(SourceFormDetents())
    }

    private func route(_ kind: SourceKind) -> some View {
        DestinationPicker(label: kind.title, selection: Binding {
            let chosen = shelf.sources.defaultRoute(kind)
            return chosen == .automatic ? (kind == .files ? .library : .inbox) : chosen
        } set: { shelf.sources.setDefault($0, for: kind) }, automatic: false)
        .accessibilityIdentifier("source-route-\(kind.rawValue)")
    }
}
#endif
