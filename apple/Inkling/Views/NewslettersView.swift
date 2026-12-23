import InklingCore
import SwiftUI

extension NewsletterSender: @retroactive Identifiable {
    public var id: String { "\(verified ? "" : "unconfirmed ")\(address)" }
}

/// The address newsletters go to, and who may send to it: a new sender waits for one decision.
struct NewsletterSections: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette

    private var account: Account { shelf.account }

    var body: some View {
        SwiftUI.Section {
            SettingsCard {
                NewsletterRow().settingsRow()
                if let problem = account.senderProblem {
                    Text(problem)
                        .font(.inter(.small, mac: 12))
                        .foregroundStyle(Color(palette.muted))
                        .accessibilityIdentifier("sender-problem")
                }
            }
        } header: {
            #if os(macOS)
            palette.heading("Newsletters")
            #endif
        } footer: {
            if account.waitingSenders.isEmpty {
                palette.caption("Someone new waits here until you approve them. After that, their letters go straight to your Inbox.")
            }
        }
        group("Waiting for you", .waiting, footer: waitingFooter)
        group("Approved", .approved, footer: "Unless it says otherwise, mail that claims one of these addresses without proof waits for you separately.")
        group("Blocked", .blocked)
    }

    private var waitingFooter: String {
        let full = account.sendersFull ? "The list is full, so some new senders are asked to try again later. " : ""
        return full + "Approve someone once and their letters go to your Inbox. Blocking deletes the ones waiting. Letters you haven’t decided about are deleted after 30 days."
    }

    @ViewBuilder private func group(_ title: String, _ state: SenderState, footer: String = "") -> some View {
        let senders = account.senders.filter { $0.state == state }
        if !senders.isEmpty {
            SwiftUI.Section {
                SettingsCard {
                    ForEach(senders) { SenderRow(sender: $0) }
                }
            } header: {
                palette.heading(title)
            } footer: {
                if !footer.isEmpty { palette.caption(footer) }
            }
        }
    }
}

private struct SenderRow: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let sender: NewsletterSender

    private var waiting: Bool { sender.state == .waiting }

    var body: some View {
        // Both choices need the row's width on a phone, so they go under the words.
        let stacked = waiting && Self.phone || typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.tight)) : AnyLayout(HStackLayout(spacing: Space.row))
        layout {
            words
            if !stacked { Spacer(minLength: Space.near) }
            HStack(spacing: Space.near) {
                if sender.state != .approved {
                    Button("Approve") { decide(true) }
                        .modifier(Prominence(primary: waiting && sender.verified))
                        .accessibilityLabel("Approve \(spoken)")
                        .accessibilityIdentifier("approve-\(sender.id)")
                }
                if sender.state != .blocked {
                    Button("Block") { decide(false) }
                        .modifier(Prominence(primary: false))
                        .accessibilityLabel("Block \(spoken)")
                        .accessibilityIdentifier("block-\(sender.id)")
                }
            }
            .disabled(shelf.account.senderBusy)
        }
        .settingsRow()
    }

    /// The name alone could be anyone's.
    private var spoken: String { "\(sender.name), \(sender.address)\(sender.verified ? "" : ", unconfirmed")" }

    private var words: some View {
        VStack(alignment: .leading, spacing: Space.tight.mac(2)) {
            Text(sender.name)
                .font(.inter(.body, weight: .medium, mac: 14))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            // The name is whatever the sender typed, so the address always shows, its domain above all.
            small(sender.address).truncationMode(.head)
            if let subject = sender.subject {
                small(sender.letters <= 1 ? subject : "\(sender.letters) letters · \(subject)")
            }
            if waiting, sender.letters == 0 {
                note("Too large to keep until you approve them, so it only arrives if it’s sent again.")
            }
            if !sender.verified { note(unconfirmed) }
        }
        .accessibilityElement(children: .combine)
    }

    private var unconfirmed: String {
        switch sender.state {
        case .waiting: "This mail doesn’t prove it’s from that address. If you approve it, anyone who uses the address can reach your Inbox."
        case .approved: "Mail from here doesn’t prove who sent it, so anyone who uses the address can reach your Inbox."
        case .blocked: "Only mail that doesn’t prove it’s from that address"
        }
    }

    private func note(_ words: String) -> some View {
        Text(words)
            .font(.inter(.small, mac: 12))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ words: String) -> some View {
        Text(words)
            .font(.inter(.small, mac: 12))
            .foregroundStyle(Color(palette.muted))
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
    }

    private func decide(_ approve: Bool) {
        Task { await shelf.account.decide(sender, approve: approve) }
    }

    private static var phone: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    private struct Prominence: ViewModifier {
        let primary: Bool

        func body(content: Content) -> some View {
            if primary {
                content.buttonStyle(InklingPrimaryButtonStyle(compact: true))
            } else {
                content.buttonStyle(InklingSecondaryButtonStyle(compact: true))
            }
        }
    }
}

/// At the top of the Inbox while a new sender waits, or a letter just asked for would seem lost.
struct WaitingSendersLink: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        let count = shelf.account.waitingSenders.count
        Button {
            #if os(iOS)
            navigator.openNewsletters()
            #else
            navigator.settingsTab = .profile
            openSettings()
            #endif
        } label: {
            HStack(spacing: Space.near) {
                Image(systemName: "envelope")
                    .accessibilityHidden(true)
                Text(count == 1 ? "1 new sender to approve" : "\(count) new senders to approve")
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.inter(.small, weight: .medium, mac: 11))
                    .accessibilityHidden(true)
            }
            .font(.inter(.body, mac: 13))
            .foregroundStyle(Color(palette.muted))
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("waiting-senders")
    }
}

#if os(iOS)
struct NewslettersView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette

    var body: some View {
        Form { NewsletterSections() }
            .settingsForm(palette)
            .contentMargins(.bottom, Space.end, for: .scrollContent)
            .navigationTitle("Newsletters")
            .task { await shelf.account.refreshSenders() }
            .refreshable { await shelf.account.refreshSenders() }
    }
}
#endif
