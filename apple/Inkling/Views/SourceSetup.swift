#if os(iOS)
import InklingCore
import SwiftUI
import UniformTypeIdentifiers

struct SourceSetup: View {
    let kind: SourceKind
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(Shelf.self) private var shelf
    @State private var address = ""
    @State private var token = ""
    @State private var feed = SubscriptionFeed.Kind.curated
    @State private var destination = SourceDestination.automatic
    @State private var automatic = true
    @State private var sendProgress = false
    @State private var submitting = false
    @State private var errorMessage: String?
    @State private var selecting = false
    @State private var bookmarks: [SourceEntry]?
    @State private var connectionTask: Task<Void, Never>?
    @FocusState private var field: Field?

    private enum Field { case address, token }

    private var needsAddress: Bool {
        [.rss, .notion, .substack].contains(kind) || (kind == .lessWrong && [.author, .topic].contains(feed))
    }

    private var valid: Bool {
        if kind == .bookmarks { return !(bookmarks ?? []).isEmpty }
        if needsAddress && address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if kind.needsToken && token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return true
    }

    private func feedName(_ feed: SubscriptionFeed.Kind) -> String {
        switch feed {
        case .frontpage: "Frontpage"
        case .author: "Author"
        case .topic: "Topic"
        default: "Curated"
        }
    }

    private var placeholder: String {
        switch kind {
        case .notion: "Database link or ID"
        case .substack: "Publication name or URL"
        case .lessWrong: feed == .topic ? "Topic name or URL" : "Author profile or URL"
        default: "Website or feed URL"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if kind == .newsletters {
                    newsletters
                } else {
                    inputs
                    filing
                    SwiftUI.Section {
                        SettingsCard {
                            if let errorMessage {
                                Text(errorMessage)
                                    .accessibilityIdentifier("source-error")
                            }
                            Button { connect() } label: {
                                Group {
                                    if submitting { ProgressView() }
                                    else { Text(confirmTitle) }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(InklingPrimaryButtonStyle())
                            .disabled(!valid || submitting)
                            .accessibilityIdentifier("source-connect")
                        }
                    }
                }
            }
            .settingsForm(palette)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: kind == .newsletters ? .confirmationAction : .cancellationAction) {
                    Button(kind == .newsletters ? "Done" : "Cancel") {
                        connectionTask?.cancel()
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $selecting, allowedContentTypes: [.commaSeparatedText, .html, .plainText, .text]) { result in
                guard case .success(let url) = result else { return }
                loadBookmarks(url)
            }
        }
        .tint(Color(palette.ink))
        .interactiveDismissDisabled(submitting)
    }

    private var confirmTitle: String {
        if kind == .bookmarks {
            guard let count = bookmarks?.count else { return "Import bookmarks" }
            return count == 1 ? "Import 1 link" : "Import \(count) links"
        }
        if kind.subscription { return "Follow" }
        return "Connect & import"
    }

    @ViewBuilder private var inputs: some View {
        SwiftUI.Section {
            SettingsCard {
                if kind == .lessWrong {
                    settingsMenu("Follow", value: feedName(feed), palette: palette) {
                        Picker("Follow", selection: $feed) {
                            ForEach([SubscriptionFeed.Kind.curated, .frontpage, .author, .topic], id: \.self) { Text(feedName($0)).tag($0) }
                        }
                    }
                    .accessibilityLabel("Follow, \(feedName(feed))")
                    .accessibilityValue("")
                    .accessibilityIdentifier("source-feed-type")
                    .onChange(of: feed) { address = "" }
                }
                if kind == .bookmarks {
                    Button { selecting = true } label: {
                        Label(bookmarks == nil ? "Choose export file" : "Choose a different file", systemImage: "folder")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("choose-bookmarks")
                    if let bookmarks {
                        ForEach(bookmarks.prefix(3), id: \.id) { entry in
                            Text(entry.title).font(.serif(.reading)).lineLimit(2)
                        }
                        if bookmarks.count == BookmarkExport.maxEntries {
                            Text("This import includes the first \(BookmarkExport.maxEntries.formatted()) links. Choose another file for the rest.")
                        }
                    }
                }
                if needsAddress {
                    TextField(placeholder, text: $address, prompt: palette.prompt(placeholder))
                        .focused($field, equals: .address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(kind.needsToken ? .next : .done)
                        .onSubmit { field = kind.needsToken ? .token : nil }
                        .accessibilityIdentifier("source-address")
                }
                if kind.needsToken {
                    SecureField("Access token", text: $token, prompt: palette.prompt("Access token"))
                        .focused($field, equals: .token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { field = nil }
                        .accessibilityIdentifier("source-token")
                    if let help {
                        Link(destination: help.url) {
                            Label(help.title, systemImage: "arrow.up.right.square")
                                .frame(minHeight: 44)
                        }
                    }
                }
            }
        } footer: {
            if let instructions { palette.caption(instructions) }
        }
        .disabled(submitting)
    }

    private var instructions: String? {
        switch kind {
        case .readwise:
            "Import all saved Reader items and highlights, including Kindle highlights. Archived items stay archived. Your token stays in this iPhone’s Keychain."
        case .notion:
            "Give your Notion connection read access to the database. Inkling imports web links and keeps the token in Keychain."
        case .raindrop:
            "Use a personal test token from your Raindrop app settings. Inkling keeps it in Keychain and imports links with collections and tags."
        case .substack:
            "Public posts arrive by RSS. For subscriber-only editions, use your Inkling newsletter address."
        default: nil
        }
    }

    private var help: (title: String, url: URL)? {
        switch kind {
        case .readwise: ("Get a Readwise token", URL(string: "https://readwise.io/access_token")!)
        case .notion: ("Manage Notion connections", URL(string: "https://www.notion.so/my-integrations")!)
        case .raindrop: ("Open Raindrop integrations", URL(string: "https://app.raindrop.io/settings/integrations")!)
        default: nil
        }
    }

    private var filing: some View {
        SwiftUI.Section {
            SettingsCard {
                DestinationPicker(label: "Save to", selection: $destination)
                if kind.refreshable {
                    Toggle("Update on open", isOn: $automatic).tint(palette.switchTint).settingsRow()
                        .accessibilityIdentifier("source-automatic")
                }
                if kind == .readwise {
                    Toggle("Send progress to Reader", isOn: $sendProgress).tint(palette.switchTint).settingsRow()
                        .accessibilityIdentifier("source-send-progress")
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: Space.near) {
                if sendProgress { palette.caption("Share reading positions for articles and EPUBs with Reader on refresh.") }
                if shelf.account.signedIn { palette.caption("Your Inkling account also syncs saved copies.") }
            }
            .listRowInsets(EdgeInsets(top: Space.tight, leading: Space.page, bottom: 0, trailing: Space.page))
        }
        .disabled(submitting)
    }

    private var newsletters: some View {
        SettingsCard {
            if let address = shelf.account.newsletterAddress {
                Text(address).textSelection(.enabled)
                Button { shelf.account.copyNewsletterAddress() } label: {
                    Label(shelf.account.copiedNewsletter ? "Copied" : "Copy address", systemImage: "doc.on.doc")
                        .frame(minHeight: 44)
                }
            } else {
                Button { shelf.account.signIn() } label: {
                    Text("Sign in with Google").frame(maxWidth: .infinity)
                }
                .buttonStyle(InklingPrimaryButtonStyle())
            }
        }
    }

    private func connect() {
        guard valid && !submitting else { return }
        field = nil
        errorMessage = nil
        submitting = true
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var source = SourceConnection(kind: kind, name: kind.title, address: needsAddress ? input : nil, destination: destination)
        source.automatic = automatic
        source.sendProgress = sendProgress
        let type: SubscriptionFeed.Kind? = kind == .lessWrong ? feed : kind == .substack ? .substack : kind == .rss ? .rss : nil
        connectionTask = Task {
            defer { submitting = false }
            do {
                try await shelf.sources.connect(source, token: token, feedKind: type, bookmarks: bookmarks)
                token = ""
                dismiss()
            } catch {
                errorMessage = Sources.explain(error)
            }
        }
    }

    private func loadBookmarks(_ url: URL) {
        submitting = true
        bookmarks = nil
        errorMessage = nil
        Task {
            defer { submitting = false }
            do {
                let links = try await Shelf.offMain {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= BookmarkExport.maxBytes else { throw BookmarkExport.Error.tooLarge }
                    return try BookmarkExport.parse(Data(contentsOf: url, options: .mappedIfSafe))
                }
                if links.isEmpty { errorMessage = "This file doesn’t contain any web links." }
                else { bookmarks = links }
            } catch BookmarkExport.Error.tooLarge {
                errorMessage = "Choose a file smaller than 25 MB."
            } catch { errorMessage = "Couldn’t read the file. Try an HTML or UTF-8 export." }
        }
    }
}
#endif
