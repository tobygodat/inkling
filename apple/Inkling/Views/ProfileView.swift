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
/// Profile on iPhone: a two-column grid of Highlights, Archive, Appearance and AI Provider, with
/// Account & Feeds and Newsletters once signed in. Every tile and the gear push a `HubRoute`, so a
/// re-tap of the tab always pops to here. A tile's context menu pins it to the tab bar.
struct ProfileView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editingTabs = false

    private var account: Account { shelf.account }

    private var columns: [GridItem] {
        let column = GridItem(.flexible(), spacing: 12)
        return dynamicTypeSize.isAccessibilitySize ? [column] : [column, column]
    }

    private var textLineLimit: Int {
        dynamicTypeSize.isAccessibilitySize ? 3 : 2
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                accountBanner

                LazyVGrid(columns: columns, spacing: 12) {
                    tile(.highlights, id: "profile-highlights", subtitle: count(shelf.totalHighlightCount, "saved", "saved")) {
                        tileIcon(PinnedShortcut.highlights.symbol)
                    }
                    tile(.archive, id: "profile-archive", subtitle: count(shelf.archive.count, "item", "items")) {
                        tileIcon(PinnedShortcut.archive.symbol)
                    }
                    tile(.appearance, id: "profile-appearance", subtitle: "\(toneLabel(shelf.look.tone)) · \(PageTypography(shelf.look).sizeLabel) pt") {
                        tonePreviewBadge
                    }
                    tile(.provider, id: "profile-provider", subtitle: providerLabel(provider: shelf.currentProvider)) {
                        tileIcon(PinnedShortcut.provider.symbol)
                    }
                    if account.signedIn {
                        tile(.account, id: "settings", subtitle: accountSubtitle) {
                            tileIcon(PinnedShortcut.account.symbol)
                        }
                        newsletterTile
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, PhoneTabDock.reservedHeight + 24)
        }
        .background(Color(palette.ground).ignoresSafeArea())
        .sheet(isPresented: $editingTabs) {
            CustomizeTabBarSheet()
                .environment(\.palette, palette)
                .tint(Color(palette.ink))
                .presentationDetents([.large])
                .presentationBackground(Color(palette.ground))
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    editingTabs = true
                } label: {
                    Image(systemName: "pin")
                        .font(.system(size: 16, weight: .medium))
                }
                .accessibilityLabel("Customize Tab Bar")
                .accessibilityIdentifier("hub-edit-tabs")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Account Settings", systemImage: "gearshape") {
                    navigator.profilePath.append(HubRoute.account)
                }
                .accessibilityIdentifier("profile-account")
            }
        }
    }

    private func count(_ n: Int, _ one: String, _ many: String) -> String {
        n == 1 ? "1 \(one)" : "\(n) \(many)"
    }

    private var accountSubtitle: String {
        let feeds = count(account.feeds.count, "feed", "feeds")
        return account.readwiseConnected ? "\(feeds) · Readwise" : feeds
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
                        .lineLimit(textLineLimit)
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
                .background(cardBackground)
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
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
                    .lineLimit(textLineLimit)
                Spacer(minLength: 8)
                Button("Try again") { account.syncNow() }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                    .accessibilityIdentifier("sync-try-again")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(cardBackground)
        }
    }

    /// Copies the newsletter address once the server has given one.
    @ViewBuilder private var newsletterTile: some View {
        if let address = account.newsletterAddress {
            Button {
                account.copyNewsletterAddress()
            } label: {
                bentoTile(
                    title: "Newsletters",
                    subtitle: account.copiedNewsletter ? "Copied" : address,
                    pinned: false,
                    subtitleLineLimit: dynamicTypeSize.isAccessibilitySize ? 3 : 1,
                    subtitleTruncation: .middle
                ) {
                    tileIcon(account.copiedNewsletter ? "checkmark" : "doc.on.doc")
                }
            }
            .buttonStyle(InklingPressStyle(scale: 0.96, pressedOpacity: 0.9))
            .accessibilityHint("Copies your newsletter address")
            .accessibilityIdentifier("copy-newsletter-address")
        } else {
            bentoTile(title: "Newsletters", subtitle: "…", pinned: false) {
                tileIcon("envelope")
            }
        }
    }

    private func tile<Icon: View>(
        _ route: HubRoute,
        id: String,
        subtitle: String,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let pinned = navigator.isPinned(route)
        return NavigationLink(value: route) {
            bentoTile(title: route.title, subtitle: subtitle, pinned: pinned, icon: icon)
        }
        .buttonStyle(InklingPressStyle(scale: 0.96, pressedOpacity: 0.9))
        .contextMenu {
            if pinned {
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
        .accessibilityValue(pinned ? "Pinned to tab bar" : "")
        .accessibilityIdentifier(id)
    }

    private func bentoTile<Icon: View>(
        title: String,
        subtitle: String,
        pinned: Bool,
        subtitleLineLimit: Int? = nil,
        subtitleTruncation: Text.TruncationMode = .tail,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                Text(title)
                    .font(.inter(16, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color(palette.ink))
                    .lineLimit(textLineLimit)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.88)
                Spacer(minLength: 4)
                if pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(palette.muted))
                        .padding(.top, 3)
                        .accessibilityHidden(true)
                }
            }
            Text(subtitle)
                .font(.inter(12.5, relativeTo: .caption))
                .foregroundStyle(Color(palette.muted))
                .monospacedDigit()
                .lineLimit(subtitleLineLimit ?? textLineLimit)
                .truncationMode(subtitleTruncation)
                .multilineTextAlignment(.leading)
                .padding(.top, 3)
            Spacer(minLength: 14)
            icon()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
        .background(cardBackground)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func tileIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(Color(palette.ink))
            .frame(width: 28, height: 28, alignment: .leading)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var tonePreviewBadge: some View {
        let badgeShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let preview = (shelf.look.tone == .light || shelf.look.tone == .dark)
            ? (palette.isDark ? shelf.palette(for: .dark) : shelf.palette(for: .light))
            : shelf.palette(for: shelf.look.tone)
        let border = preview.isDark ? Color.white.opacity(0.18) : Color(preview.hairline)
        Text("Aa")
            .font(.custom(Fonts.serifSemibold, fixedSize: 12))
            .foregroundStyle(Color(preview.ink))
            .frame(width: 28, height: 28)
            .background(Color(preview.ground))
            .clipShape(badgeShape)
            .overlay {
                badgeShape.strokeBorder(border, lineWidth: 0.75)
            }
            .accessibilityHidden(true)
    }

    private var cardBackground: some View {
        HubCard(palette: palette, radius: 22)
    }

    private func toneLabel(_ tone: Tone) -> String {
        tone == .light || tone == .dark ? "Auto" : String(describing: tone).capitalized
    }
}

/// A hub card: Segment, under a crisp 1 pt outline of Muted that reads on every paper.
private struct HubCard: View {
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

/// Sheet for pinning, unpinning, or explicitly swapping up to two shortcuts on the bottom tab bar.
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
                .foregroundStyle(Color(pinned ? palette.ink : palette.muted))
                .frame(width: 24, alignment: .center)
            Text(shortcut.title)
                .font(.inter(15.5, weight: pinned ? .semibold : .regular, relativeTo: .body))
                .foregroundStyle(Color(palette.ink))
            Spacer(minLength: 8)
            if pinned {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color(palette.ink))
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
