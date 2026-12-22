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
                        withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                            navigator.unpin(shortcut)
                        }
                    } label: {
                        Label(shortcut.title, systemImage: "checkmark")
                    }
                } else if navigator.canPinMore {
                    Button {
                        withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                            navigator.pin(shortcut)
                        }
                    } label: {
                        Label(shortcut.title, systemImage: shortcut.symbol)
                    }
                } else {
                    Menu {
                        ForEach(navigator.pinnedShortcuts) { existing in
                            Button("Replace \(existing.title)", systemImage: "arrow.left.arrow.right") {
                                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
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
                Divider().overlay(Color(palette.hairline))
                row(.highlights, id: "profile-highlights", detail: "\(shelf.totalHighlightCount + shelf.sources.markCount)")
                row(.archive, id: "profile-archive", detail: "\(shelf.archive.count)")
                row(.sources, id: "profile-sources", detail: sourceDetail)
                Divider().overlay(Color(palette.hairline)).padding(.vertical, 6)
                row(.appearance, id: "profile-appearance", detail: "\(toneLabel(shelf.look.tone)) · \(PageTypography(shelf.look.scaled(for: dynamicTypeSize)).sizeLabel) pt")
                Button { editingTabs = true } label: {
                    label("Tabs & haptics", icon: "slider.horizontal.3", detail: "")
                }
                .buttonStyle(InklingRowPressStyle())
                .accessibilityIdentifier("hub-edit-tabs")
                row(.provider, id: "profile-provider", detail: providerLabel(provider: shelf.currentProvider))
                if account.signedIn {
                    row(.account, id: "settings", detail: accountSubtitle)
                    newsletter
                }
                accountBanner.padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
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
    @ViewBuilder private var accountBanner: some View {
        if !account.signedIn {
            Button {
                account.signIn()
            } label: {
                HStack(spacing: 12) {
                    Text("Sign in with Google")
                        .font(.inter(16, weight: .semibold, relativeTo: .body))
                        .foregroundStyle(Color(palette.ink))
                        .lineLimit(nil)
                    Spacer(minLength: 8)
                    if account.signingIn {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(palette.surface))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color(palette.ink)))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(palette.segment), in: .rect(cornerRadius: 16))
                .contentShape(.rect)
            }
            .buttonStyle(InklingPressStyle(scale: 0.975, pressedOpacity: 0.9))
            .disabled(account.signingIn)
            .accessibilityIdentifier("sign-in-google")
        } else if account.syncStopped {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color(palette.ink))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("Sync stopped")
                    .font(.inter(15, weight: .semibold, relativeTo: .callout))
                    .foregroundStyle(Color(palette.ink))
                    .lineLimit(nil)
                Spacer(minLength: 8)
                Button("Try again") { account.syncNow() }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                    .accessibilityIdentifier("sync-try-again")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(palette.segment), in: .rect(cornerRadius: 16))
        }
    }

    @ViewBuilder private var newsletter: some View {
        if let address = account.newsletterAddress {
            Button { account.copyNewsletterAddress() } label: {
                label("Newsletters", icon: "envelope", detail: account.copiedNewsletter ? "Copied" : address, copy: true)
            }
            .buttonStyle(InklingPressStyle())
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

    private func label(_ title: String, icon: String, detail: String,
                       pinned: Bool = false, copy: Bool = false, iconColor: Color? = nil) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                        : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 12) {
            Image(systemName: icon).font(.body).frame(width: 25)
                .foregroundStyle(iconColor ?? Color(palette.ink))
                .accessibilityHidden(true)
            layout {
                Text(title)
                    .font(.inter(16, weight: .medium, relativeTo: .body))
                    .layoutPriority(1)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 2) }
                if !detail.isEmpty {
                    Text(detail)
                        .font(.inter(14, relativeTo: .subheadline))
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
                    .font(.footnote)
                    .foregroundStyle(Color(palette.navigation))
                    .accessibilityLabel("Pinned to tab bar")
            }
            Image(systemName: copy ? "doc.on.doc" : "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(palette.muted))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color(palette.ink))
        .padding(.vertical, 10)
        .frame(minHeight: 54)
        .contentShape(.rect)
    }

    @ViewBuilder private func pinOptions(_ route: PinnedShortcut) -> some View {
        if navigator.isPinned(route) {
            Button("Unpin from Tab Bar", systemImage: "pin.slash") {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                    navigator.unpin(route)
                }
            }
        } else if navigator.canPinMore {
            Button("Pin to Tab Bar", systemImage: "pin") {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                    navigator.pin(route)
                }
            }
        } else {
            ForEach(navigator.pinnedShortcuts) { existing in
                Button("Replace \(existing.title)", systemImage: "arrow.triangle.2.circlepath") {
                    withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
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

/// A hub card: Segment, under a crisp 1 pt outline of Muted that reads on every paper.
struct HubCard: View {
    let palette: Palette
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(Color(palette.segment))
            .overlay {
                shape.strokeBorder(Color(palette.muted).opacity(palette.isDark ? 0.42 : 0.36), lineWidth: 1)
            }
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
                .frame(minHeight: 50)
            Divider()
            Toggle("Haptic feedback", isOn: $haptics)
                .accessibilityIdentifier("tab-haptics")
                .accessibilityHint("For tabs, opening pages and adjusting controls")
                .frame(minHeight: 50)
        }
        .font(.inter(15.5, relativeTo: .body))
        .foregroundStyle(Color(palette.ink))
        .tint(palette.switchTint)
        .padding(.horizontal, 16)
        .background { HubCard(palette: palette, radius: 20) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    PhoneTabDock(preview: true)
                    options
                    Text("Shortcuts")
                        .font(.serif(20, weight: .semibold, relativeTo: .headline))
                        .foregroundStyle(Color(palette.ink))
                        .padding(.top, 16)
                    VStack(spacing: 0) {
                        ForEach(Array(PinnedShortcut.allCases.enumerated()), id: \.element.id) { index, shortcut in
                            shortcutRow(shortcut)
                            if index < PinnedShortcut.allCases.count - 1 {
                                Divider()
                                    .overlay(Color(palette.hairline).opacity(palette.isDark ? 0.65 : 0.85))
                                    .padding(.leading, 50)
                            }
                        }
                    }
                    .background { HubCard(palette: palette, radius: 20) }

                    Text("Pin up to \(Navigator.maxPinnedShortcuts) shortcuts.")
                        .font(.inter(12.5, relativeTo: .caption))
                        .foregroundStyle(Color(palette.muted))
                        .padding(.horizontal, 16)
                }
                .padding(16)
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
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                    navigator.unpin(shortcut)
                }
            } label: {
                rowContent(shortcut: shortcut, pinned: true, needsSwap: false)
            }
            .buttonStyle(InklingPressStyle(scale: 0.97, pressedOpacity: 0.86))
            .accessibilityLabel("\(shortcut.title), pinned")
            .accessibilityHint("Double tap to unpin from tab bar")
        } else if navigator.canPinMore {
            Button {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                    navigator.pin(shortcut)
                }
            } label: {
                rowContent(shortcut: shortcut, pinned: false, needsSwap: false)
            }
            .buttonStyle(InklingPressStyle(scale: 0.97, pressedOpacity: 0.86))
            .accessibilityLabel("\(shortcut.title), not pinned")
            .accessibilityHint("Double tap to pin to tab bar")
        } else {
            Menu {
                ForEach(navigator.pinnedShortcuts) { existing in
                    Button("Replace \(existing.title)", systemImage: "arrow.triangle.2.circlepath") {
                        withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                            navigator.replacePin(existing, with: shortcut)
                        }
                    }
                }
            } label: {
                rowContent(shortcut: shortcut, pinned: false, needsSwap: true)
            }
            .buttonStyle(InklingPressStyle(scale: 0.97, pressedOpacity: 0.86))
            .accessibilityLabel("\(shortcut.title), replace a pinned tab")
        }
    }

    private func rowContent(shortcut: PinnedShortcut, pinned: Bool, needsSwap: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: pinned ? shortcut.activeSymbol : shortcut.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color(pinned ? palette.navigation : palette.muted))
                .frame(width: 24, alignment: .center)
            Text(shortcut.title)
                .font(.inter(15.5, weight: pinned ? .semibold : .regular, relativeTo: .body))
                .foregroundStyle(Color(palette.ink))
            Spacer(minLength: 8)
            if pinned {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color(palette.navigation))
            } else if needsSwap {
                HStack(spacing: 4) {
                    Text("Swap")
                        .font(.inter(12.5, weight: .medium, relativeTo: .caption))
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Color(palette.muted))
            } else {
                Image(systemName: "circle")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(Color(palette.muted).opacity(0.6))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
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
                        palette.caption("Newsletters")
                    }
                }
                SwiftUI.Section {
                    SettingsCard {
                        ReadingRows()
                    }
                } header: {
                    palette.caption("Reading")
                }
            }
            .settingsForm(palette)
        }
    }
}
#endif
