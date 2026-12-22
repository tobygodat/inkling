import InklingCore
import SwiftUI

/// Account sign-in, sync status, Readwise and MCP Agents address. Shared between Mac Settings and
/// the iPhone Settings sheet.
struct AccountSettingsView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var showingReadwiseField = false
    @State private var readwiseToken = ""
    @State private var confirmingSignOut = false
    @FocusState private var readwiseFocused: Bool
    /// On iPhone, Settings puts Feeds right beside Readwise in one grouped form.
    var includeFeeds = false

    private var account: Account { shelf.account }

    var body: some View {
        if !account.signedIn {
            signedOutView
        } else {
            Form {
                if account.syncStopped {
                    SwiftUI.Section {
                        SettingsCard {
                            HStack {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(.primary)
                                        .frame(width: 6, height: 6)
                                    Text("Sync stopped")
                                }
                                Spacer()
                                Button("Try again") { account.syncNow() }
                                    .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                                    .accessibilityIdentifier("sync-try-again")
                            }
                        }
                    }
                }

                #if os(macOS)
                SwiftUI.Section {
                    accountSectionCard
                } header: {
                    palette.caption("Account")
                }
                #else
                SwiftUI.Section {
                    accountSectionCard
                }
                #endif

                SwiftUI.Section {
                    SettingsCard {
                        if account.readwiseConnected {
                            LabeledContent {
                                Button("Disconnect") {
                                    Task { await account.disconnectReadwise() }
                                }
                                #if os(macOS)
                                .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                                #endif
                                .disabled(account.readwiseBusy)
                                .accessibilityIdentifier("readwise-disconnect")
                            } label: {
                                Label("Connected", systemImage: "checkmark.circle.fill")
                            }
                        } else if showingReadwiseField {
                            HStack(spacing: 8) {
                                SecureField("", text: $readwiseToken, prompt: palette.prompt("Readwise access token"))
                                    .labelsHidden()
                                    .autocorrectionDisabled()
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    #endif
                                    .focused($readwiseFocused)
                                    .onSubmit { connectReadwise() }
                                    .accessibilityIdentifier("readwise-token-field")
                                Button("Connect") {
                                    connectReadwise()
                                }
                                .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                                .disabled(readwiseToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || account.readwiseBusy)
                                .accessibilityIdentifier("readwise-submit")
                            }
                            #if os(iOS)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            #endif
                        } else {
                            LabeledContent("Readwise") {
                                Button("Connect") {
                                    account.problem = nil
                                    showingReadwiseField = true
                                }
                                #if os(macOS)
                                .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                                #endif
                                .accessibilityIdentifier("readwise-connect")
                            }
                        }
                    }
                } header: {
                    palette.caption("Readwise")
                } footer: {
                    #if os(iOS)
                    palette.caption("Your Inkling server uses this token to export highlights and receive new books. To import older saves and Kindle highlights on this iPhone, open Profile → Sources.")
                    #else
                    palette.caption("Your access token from readwise.io/access_token goes straight to your Inkling server and is never stored on this device.")
                    #endif
                }

                if includeFeeds {
                    FeedsFormSections()
                }

                SwiftUI.Section {
                    SettingsCard {
                        LabeledContent("Agents") {
                            Button(account.copiedAgents ? "Copied" : "Copy address") {
                                account.copyAgentsAddress()
                            }
                            #if os(macOS)
                            .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                            #endif
                            .disabled(account.agentsAddress == nil)
                            .accessibilityIdentifier("copy-agents-address")
                        }
                    }
                } footer: {
                    palette.caption("Connect Claude or ChatGPT to your library and drafts over MCP.")
                }

                if let problem = account.problem {
                    SwiftUI.Section {
                        SettingsCard {
                            Text(problem)
                                .font(.inter(12, relativeTo: .caption))
                                .foregroundStyle(Color(palette.muted))
                                .accessibilityIdentifier("account-problem")
                        }
                    }
                }
            }
            .settingsForm(palette)
            #if os(iOS)
            .contentMargins(.bottom, 32, for: .scrollContent)
            #endif
            .scrollDismissesKeyboard(.interactively)
            .task {
                if includeFeeds {
                    await account.refreshFeeds()
                }
            }
        }
    }

    private var accountSectionCard: some View {
        SettingsCard {
            LabeledContent("Google") {
                HStack(spacing: 12) {
                    if account.syncing {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("Sign out") { confirmingSignOut = true }
                        #if os(macOS)
                        .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                        #endif
                        .accessibilityIdentifier("sign-out")
                        .alert("Sign out of Inkling?", isPresented: $confirmingSignOut) {
                            Button("Sign out") { account.signOut() }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Sync will stop. Your library and drafts will stay on this device.")
                        }
                }
            }
            LabeledContent("Sync") {
                Button(account.syncing ? "Syncing…" : "Sync Now") { account.syncNow() }
                    #if os(macOS)
                    .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                    #endif
                    .disabled(account.syncing)
                    .accessibilityIdentifier("sync-now")
            }
        }
    }

    private var signedOutView: some View {
        VStack(spacing: 18) {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color(palette.muted))

            VStack(spacing: 6) {
                Text("Sign in to Inkling")
                    .font(.serif(22, weight: .semibold, relativeTo: .title2))
                    .foregroundStyle(Color(palette.ink))
                Text("Sync documents, books, reading places and highlights across your Mac and iPhone, follow RSS feeds, and connect Readwise.")
                    .font(.inter(13, relativeTo: .callout))
                    .foregroundStyle(Color(palette.muted))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }

            Button {
                account.signIn()
            } label: {
                HStack(spacing: 8) {
                    if account.signingIn {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text("Sign in with Google")
                }
            }
            .buttonStyle(InklingPrimaryButtonStyle())
            .disabled(account.signingIn)
            .accessibilityIdentifier("sign-in-google")

            if let problem = account.problem {
                Text(problem)
                    .font(.inter(12, relativeTo: .caption))
                    .foregroundStyle(Color(palette.muted))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                    .accessibilityIdentifier("account-problem")
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollContentBackground(.hidden)
        .background(Color(palette.ground).ignoresSafeArea())
    }

    private func connectReadwise() {
        let token = readwiseToken
        readwiseFocused = false
        Task {
            let ok = await account.connectReadwise(token: token)
            if ok {
                readwiseToken = ""
                showingReadwiseField = false
            }
        }
    }
}

/// Reusable Form sections for following and unfollowing RSS and Atom feeds.
struct FeedsFormSections: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var feedURL = ""
    @FocusState private var fieldFocused: Bool

    private var account: Account { shelf.account }

    var body: some View {
        SwiftUI.Section {
            SettingsCard {
                HStack(spacing: 8) {
                    TextField("", text: $feedURL, prompt: palette.prompt("Feed or site URL"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .focused($fieldFocused)
                        .onSubmit { follow() }
                        .accessibilityIdentifier("feed-url-field")
                    Button("Follow") {
                        follow()
                    }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                    .disabled(feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || account.feedBusy)
                    .accessibilityIdentifier("follow-feed")
                }
                #if os(iOS)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                #endif
                if let problem = account.feedProblem {
                    Text(problem)
                        .font(.inter(12, relativeTo: .caption))
                        .foregroundStyle(Color(palette.muted))
                        .accessibilityIdentifier("feed-problem")
                }
            }
        } header: {
            palette.caption("Follow a Feed")
        } footer: {
            palette.caption("Paste an RSS or Atom feed address, or a site’s address to discover its feed.")
        }

        SwiftUI.Section {
            SettingsCard {
                if account.feeds.isEmpty {
                    Text(account.feedsLoading ? "Loading feeds…" : "No feeds followed yet.")
                        .font(.inter(13, relativeTo: .callout))
                        .foregroundStyle(Color(palette.muted))
                } else {
                    ForEach(account.feeds, id: \.id) { feed in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feed.title)
                                    .font(.inter(14, weight: .medium, relativeTo: .body))
                                    .lineLimit(1)
                                Text(feed.url)
                                    .font(.inter(12, relativeTo: .caption))
                                    .foregroundStyle(Color(palette.muted))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let error = feed.lastError, !error.isEmpty {
                                    Text(error)
                                        .font(.inter(11, relativeTo: .caption2))
                                        .foregroundStyle(Color(palette.muted))
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 8)
                            Button("Unfollow") {
                                Task { await account.unfollowFeed(feed) }
                            }
                            #if os(macOS)
                            .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                            #endif
                            .disabled(account.feedBusy)
                            .accessibilityIdentifier("unfollow-feed-\(feed.title)")
                        }
                        #if os(iOS)
                        .swipeActions(edge: .trailing) {
                            Button("Unfollow") {
                                Task { await account.unfollowFeed(feed) }
                            }
                            .tint(Color(palette.isDark ? palette.segment : palette.ink))
                        }
                        #endif
                    }
                }
            }
        } header: {
            palette.caption("Followed Feeds")
        } footer: {
            palette.caption("New posts arrive in your Inbox on sync. Unfollowing keeps articles already in your library.")
        }
    }

    private func follow() {
        let url = feedURL
        fieldFocused = false
        Task {
            if await account.followFeed(url: url) {
                feedURL = ""
            }
        }
    }
}

/// Dedicated Feeds settings screen (Mac Settings "Feeds" tab).
struct FeedsSettingsView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette

    var body: some View {
        if !shelf.account.signedIn {
            ContentUnavailableView {
                Label {
                    Text("Sign in to follow feeds")
                        .font(.inter(18, weight: .semibold, relativeTo: .title3))
                        .foregroundStyle(Color(palette.ink))
                } icon: {
                    Image(systemName: "dot.radiowaves.up.forward")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(Color(palette.muted))
                }
            } description: {
                Text("RSS and Atom feeds are polled by your Inkling server and arrive in your Inbox.")
                    .font(.inter(14, relativeTo: .subheadline))
                    .foregroundStyle(Color(palette.muted))
            } actions: {
                Button("Sign in with Google") {
                    shelf.account.signIn()
                }
                .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                .disabled(shelf.account.signingIn)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(palette.ground).ignoresSafeArea())
        } else {
            Form {
                FeedsFormSections()
            }
            .settingsForm(palette)
            #if os(iOS)
            .contentMargins(.bottom, 32, for: .scrollContent)
            #endif
            .scrollDismissesKeyboard(.interactively)
            .task { await shelf.account.refreshFeeds() }
        }
    }
}
