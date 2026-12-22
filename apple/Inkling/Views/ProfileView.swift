import InklingCore
import SwiftUI

/// The newsletter address and its Copy button, while signed in.
struct NewsletterRow: View {
    @Environment(Shelf.self) private var shelf

    var body: some View {
        if let address = shelf.account.newsletterAddress {
            LabeledContent {
                Button(shelf.account.copiedNewsletter ? "Copied" : "Copy") { shelf.account.copyNewsletterAddress() }
                    #if os(macOS)
                    .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                    #endif
                    .accessibilityIdentifier("copy-newsletter-address")
            } label: {
                Text(address)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }
}

/// Highlights and Archive, each with how many it holds.
struct ReadingRows: View {
    @Environment(Shelf.self) private var shelf

    var body: some View {
        NavigationLink {
            HighlightsView()
        } label: {
            LabeledContent("Highlights", value: "\(shelf.totalHighlightCount)")
        }
        .accessibilityIdentifier("profile-highlights")
        NavigationLink {
            ArchiveView()
        } label: {
            LabeledContent("Archive", value: "\(shelf.archive.count)")
        }
        .accessibilityIdentifier("profile-archive")
    }
}

#if os(iOS)
struct ProfileActions: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if shelf.account.signedIn {
            Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                shelf.account.syncNow()
            }
            Divider()
        }
        Menu("Pin to Tab Bar", systemImage: "pin") {
            ForEach(PinnedShortcut.allCases) { shortcut in
                if navigator.isPinned(shortcut) {
                    Button {
                        withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                            navigator.unpin(shortcut)
                        }
                    } label: {
                        Label(shortcut.title, systemImage: "checkmark")
                    }
                } else if navigator.canPinMore {
                    Button {
                        withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                            navigator.pin(shortcut)
                        }
                    } label: {
                        Label(shortcut.title, systemImage: shortcut.symbol)
                    }
                } else {
                    Menu {
                        ForEach(navigator.pinnedShortcuts) { existing in
                            Button("Replace \(existing.title)", systemImage: "arrow.left.arrow.right") {
                                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                                    navigator.replacePin(existing, with: shortcut)
                                }
                            }
                        }
                    } label: {
                        Label(shortcut.title, systemImage: shortcut.symbol)
                    }
                }
            }
        }
    }
}

/// The activity summary and destinations share the same push and pin behavior.
struct ProfileView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editingTabs = false

    private var account: Account { shelf.account }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ActivityLink().contextMenu { pinOptions(.activity) }
                SettingsRule()
                row(.highlights, id: "profile-highlights", detail: "\(shelf.totalHighlightCount + shelf.sources.markCount)")
                row(.archive, id: "profile-archive", detail: "\(shelf.archive.count)")
                row(.sources, id: "profile-sources", detail: sourceDetail)
                SettingsRule()
                row(.appearance, id: "profile-appearance", detail: "\(toneLabel(shelf.look.tone)) · \(PageTypography(shelf.look.scaled(for: dynamicTypeSize)).sizeLabel) pt")
                Button { editingTabs = true } label: {
                    label("Tabs & haptics", icon: "slider.horizontal.3", detail: "")
                }
                .buttonStyle(InklingRowPressStyle())
                .accessibilityIdentifier("hub-edit-tabs")
                row(.provider, id: "profile-provider", detail: providerLabel(provider: shelf.currentProvider))
                SettingsRule()
                accountRows
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.end)
        }
        .background(Color(palette.ground).ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ProfilePhotoEditor() }
                .sharedBackgroundVisibility(.hidden)
        }
        .sheet(isPresented: $editingTabs) {
            CustomizeTabBarSheet()
                .environment(\.palette, palette)
                .tint(Color(palette.ink))
                .presentationDetents([.large])
                .presentationBackground(Color(palette.ground))
        }
    }

    private func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "1 \(one)" : "\(n) \(many)"
    }

    private var accountSubtitle: String {
        let feeds = count(account.feeds.count, "feed", "feeds")
        return account.readwiseConnected ? "\(feeds) · Readwise" : feeds
    }

    private var sourceDetail: String {
        if shelf.sources.working != nil { return "Updating…" }
        let count = shelf.sources.catalog.connections.filter { $0.kind.refreshable }.count
        return count == 0 ? "Import" : "\(count) connected"
    }

    /// Signing in while signed out, and a sync that stopped. Nothing shows while sync works.
    @ViewBuilder private var accountRows: some View {
        if account.signedIn {
            if account.syncStopped {
                HStack(spacing: Space.row) {
                    Circle()
                        .frame(width: 8, height: 8)
                        .frame(width: Space.group)
                        .accessibilityHidden(true)
                    Text("Sync stopped")
                        .font(.inter(.body))
                    Spacer(minLength: Space.near)
                    Button("Try again") { account.syncNow() }
                        .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                        .accessibilityIdentifier("sync-try-again")
                }
                .foregroundStyle(Color(palette.ink))
                .settingsRow()
            }
            row(.account, id: "settings", detail: accountSubtitle)
            newsletter
        } else {
            Button { account.signIn() } label: {
                label("Sign in with Google", icon: "person.crop.circle", detail: "", mark: account.signingIn ? nil : "arrow.up.right")
            }
            .buttonStyle(InklingRowPressStyle())
            .disabled(account.signingIn)
            .accessibilityIdentifier("sign-in-google")
        }
    }

    @ViewBuilder private var newsletter: some View {
        if let address = account.newsletterAddress {
            Button { account.copyNewsletterAddress() } label: {
                label("Newsletters", icon: "envelope", detail: account.copiedNewsletter ? "Copied" : address, mark: "doc.on.doc")
            }
            .buttonStyle(InklingRowPressStyle())
            .accessibilityHint("Copies your newsletter address")
            .accessibilityIdentifier("copy-newsletter-address")
        }
    }

    private func row(_ route: PinnedShortcut, id: String, detail: String) -> some View {
        let pinned = navigator.isPinned(route)
        return NavigationLink(value: PhoneRoute.destination(route)) {
            label(route.title, icon: route.symbol, detail: detail, pinned: pinned,
                  iconColor: route == .provider ? Color(palette.ask) : nil)
        }
        .buttonStyle(InklingRowPressStyle())
        .contextMenu { pinOptions(route) }
        .accessibilityIdentifier(id)
    }

    /// `mark` ends the row with what a tap does; without one it is at work.
    private func label(_ title: String, icon: String, detail: String,
                       pinned: Bool = false, mark: String? = "chevron.right", iconColor: Color? = nil) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.tight))
                                                        : AnyLayout(HStackLayout(spacing: Space.near))
        return HStack(spacing: Space.row) {
            Image(systemName: icon).rowSymbol()
                .foregroundStyle(iconColor ?? Color(palette.ink))
                .accessibilityHidden(true)
            layout {
                Text(title)
                    .font(.inter(.body))
                    .layoutPriority(1)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if !detail.isEmpty {
                    Text(detail)
                        .font(.inter(.body))
                        .foregroundStyle(Color(palette.muted))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .truncationMode(.middle)
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            if pinned {
                Image(systemName: "pin.fill")
                    .font(.inter(.small))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(Color(palette.navigation))
                    .accessibilityLabel("Pinned to tab bar")
            }
            if let mark {
                Image(systemName: mark)
                    .font(.inter(.small, weight: .medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(Color(palette.muted))
                    .accessibilityHidden(true)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .foregroundStyle(Color(palette.ink))
        .padding(.vertical, Space.near)
        .settingsRow()
        .contentShape(.rect)
    }

    @ViewBuilder private func pinOptions(_ route: PinnedShortcut) -> some View {
        if navigator.isPinned(route) {
            Button("Unpin from Tab Bar", systemImage: "pin.slash") {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                    navigator.unpin(route)
                }
            }
        } else if navigator.canPinMore {
            Button("Pin to Tab Bar", systemImage: "pin") {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                    navigator.pin(route)
                }
            }
        } else {
            ForEach(navigator.pinnedShortcuts) { existing in
                Button("Replace \(existing.title)", systemImage: "arrow.triangle.2.circlepath") {
                    withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                        navigator.replacePin(existing, with: route)
                    }
                }
            }
        }
    }

    private func toneLabel(_ tone: Tone) -> String {
        tone == .light || tone == .dark ? "Auto" : String(describing: tone).capitalized
    }
}

/// Sheet for pinning, unpinning, or explicitly swapping up to three shortcuts on the bottom tab bar.
private struct CustomizeTabBarSheet: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("inkling.tabLabels") private var labels = true
    @AppStorage("inkling.tabHaptics") private var haptics = true

    private var options: some View {
        VStack(spacing: 0) {
            Toggle("Show tab names", isOn: $labels)
                .accessibilityIdentifier("tab-labels")
                .settingsRow()
            Toggle("Haptic feedback", isOn: $haptics)
                .accessibilityIdentifier("tab-haptics")
                .accessibilityHint("For tabs, opening pages and adjusting controls")
                .settingsRow()
        }
        .font(.inter(.body))
        .foregroundStyle(Color(palette.ink))
        .tint(palette.switchTint)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PhoneTabDock(preview: true)
                        .padding(.bottom, Space.near)
                    options
                    palette.heading("Shortcuts")
                        .padding(.top, Space.group)
                        .padding(.bottom, Space.tight)
                    ForEach(PinnedShortcut.allCases, content: shortcutRow)
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, Space.inset)
            }
            .background(Color(palette.ground).ignoresSafeArea())
            .navigationTitle("Customize Tab Bar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private func shortcutRow(_ shortcut: PinnedShortcut) -> some View {
        let pinned = navigator.isPinned(shortcut)
        if pinned {
            Button {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                    navigator.unpin(shortcut)
                }
            } label: {
                rowContent(shortcut: shortcut, pinned: true, needsSwap: false)
            }
            .buttonStyle(InklingRowPressStyle())
            .accessibilityLabel("\(shortcut.title), pinned")
            .accessibilityHint("Double tap to unpin from tab bar")
        } else if navigator.canPinMore {
            Button {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                    navigator.pin(shortcut)
                }
            } label: {
                rowContent(shortcut: shortcut, pinned: false, needsSwap: false)
            }
            .buttonStyle(InklingRowPressStyle())
            .accessibilityLabel("\(shortcut.title), not pinned")
            .accessibilityHint("Double tap to pin to tab bar")
        } else {
            Menu {
                ForEach(navigator.pinnedShortcuts) { existing in
                    Button("Replace \(existing.title)", systemImage: "arrow.triangle.2.circlepath") {
                        withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                            navigator.replacePin(existing, with: shortcut)
                        }
                    }
                }
            } label: {
                rowContent(shortcut: shortcut, pinned: false, needsSwap: true)
            }
            .buttonStyle(InklingRowPressStyle())
            .accessibilityLabel("\(shortcut.title), replace a pinned tab")
        }
    }

    private func rowContent(shortcut: PinnedShortcut, pinned: Bool, needsSwap: Bool) -> some View {
        HStack(spacing: Space.row) {
            Image(systemName: pinned ? shortcut.activeSymbol : shortcut.symbol)
                .rowSymbol()
                .foregroundStyle(Color(pinned ? palette.navigation : palette.muted))
            Text(shortcut.title)
                .font(.inter(.body, weight: pinned ? .medium : .regular))
                .foregroundStyle(Color(palette.ink))
            Spacer(minLength: Space.near)
            if pinned {
                Image(systemName: "checkmark.circle.fill")
                    .font(.inter(.reading))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(Color(palette.navigation))
            } else if needsSwap {
                HStack(spacing: Space.tight) {
                    Text("Swap")
                        .font(.inter(.small, weight: .medium))
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.inter(.small, weight: .medium))
                }
                .foregroundStyle(Color(palette.muted))
            } else {
                Image(systemName: "circle")
                    .font(.inter(.reading))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(Color(palette.muted))
            }
        }
        .settingsRow()
        .contentShape(.rect)
    }
}
#else
/// Profile in the Mac's Settings: where newsletters go, and the highlights and the archive.
struct ProfileSettingsView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            Form {
                if shelf.account.signedIn {
                    SwiftUI.Section { SettingsCard { NewsletterRow() } } header: {
                        palette.heading("Newsletters")
                    }
                }
                SwiftUI.Section {
                    SettingsCard {
                        ReadingRows()
                    }
                } header: {
                    palette.heading("Reading")
                }
            }
            .settingsForm(palette)
        }
    }
}
#endif
