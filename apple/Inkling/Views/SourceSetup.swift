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
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color(palette.ink))
                            .font(.inter(14, relativeTo: .subheadline))
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("source-error")
                    }
                    SwiftUI.Section {
                        Button { connect() } label: {
                            Group {
                                if submitting { ProgressView().tint(Color(palette.ground)) }
                                else { Text(confirmTitle) }
                            }
                            .foregroundStyle(Color(palette.ground))
                            .font(.inter(16, weight: .semibold, relativeTo: .body))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color(palette.navigation).opacity(valid ? 1 : 0.52), in: .capsule)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(InklingPressStyle())
                        .disabled(!valid || submitting)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("source-connect")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(palette.ground))
            .foregroundStyle(Color(palette.ink))
            .font(.inter(16, relativeTo: .body))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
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
        .tint(Color(palette.navigation))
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
            if kind == .lessWrong {
                Picker("Follow", selection: $feed) {
                    Text("Curated").tag(SubscriptionFeed.Kind.curated)
                    Text("Frontpage").tag(SubscriptionFeed.Kind.frontpage)
                    Text("Author").tag(SubscriptionFeed.Kind.author)
                    Text("Topic").tag(SubscriptionFeed.Kind.topic)
                }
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
                        Text(entry.title).font(.serif(16, weight: .semibold, relativeTo: .body)).lineLimit(2)
                    }
                    if bookmarks.count == BookmarkExport.maxEntries {
                        Text("This import includes the first \(BookmarkExport.maxEntries.formatted()) links. Choose another file for the rest.")
                            .font(.inter(14, relativeTo: .subheadline))
                    }
                }
            }
            if needsAddress {
                TextField(placeholder, text: $address)
                    .focused($field, equals: .address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(kind.needsToken ? .next : .done)
                    .onSubmit { field = kind.needsToken ? .token : nil }
                    .accessibilityIdentifier("source-address")
            }
            if kind.needsToken {
                SecureField("Access token", text: $token)
                    .focused($field, equals: .token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { field = nil }
                    .accessibilityIdentifier("source-token")
                if let help {
                    Link(destination: help.url) {
                        Label(help.title, systemImage: "arrow.up.right.square")
                            .font(.inter(15, weight: .medium, relativeTo: .body))
                            .foregroundStyle(Color(palette.navigation))
                            .frame(minHeight: 44)
                    }
                }
            }
        } footer: {
            Text(instructions).font(.inter(13, relativeTo: .footnote))
        }
        .listRowBackground(Color(palette.surface))
        .disabled(submitting)
    }

    private var instructions: String {
        switch kind {
        case .readwise:
            "Import all saved Reader items and highlights, including Kindle highlights. Archived items stay archived. Your token stays in this iPhone’s Keychain."
        case .notion:
            "Give your Notion connection read access to the database. Inkling imports web links and keeps the token in Keychain."
        case .raindrop:
            "Use a personal test token from your Raindrop app settings. Inkling keeps it in Keychain and imports links with collections and tags."
        case .bookmarks:
            "Choose an Instapaper, Pocket or Raindrop CSV, an HTML bookmarks file, or a list of links. Inkling skips duplicates."
        case .lessWrong:
            "Start with recent posts. Follow an author or topic by pasting its LessWrong page."
        case .substack:
            "Public posts arrive by RSS. For subscriber-only editions, use your Inkling newsletter address."
        default:
            "Inkling looks for an RSS or Atom feed and saves the latest posts for offline reading."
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
            DestinationPicker(label: "Save to", selection: $destination)
            if kind.refreshable {
                Toggle("Update on open", isOn: $automatic).tint(palette.switchTint)
                    .accessibilityIdentifier("source-automatic")
            }
            if kind == .readwise {
                Toggle("Send progress to Reader", isOn: $sendProgress).tint(palette.switchTint)
                    .accessibilityIdentifier("source-send-progress")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if destination == .automatic { Text("Articles go to Inbox. Books and PDFs go to Library.") }
                if sendProgress { Text("Share reading positions for articles and EPUBs with Reader on refresh.") }
                if shelf.account.signedIn { Text("Your Inkling account also syncs saved copies.") }
            }
            .font(.inter(13, relativeTo: .footnote))
        }
        .listRowBackground(Color(palette.surface))
        .disabled(submitting)
    }

    private var newsletters: some View {
        SwiftUI.Section {
            if let address = shelf.account.newsletterAddress {
                Text(address).textSelection(.enabled).font(.serif(19, weight: .semibold, relativeTo: .headline))
                Button { shelf.account.copyNewsletterAddress() } label: {
                    Label(shelf.account.copiedNewsletter ? "Copied" : "Copy address", systemImage: "doc.on.doc")
                        .frame(minHeight: 44)
                }
            } else {
                Button("Sign in with Google") { shelf.account.signIn() }
            }
        } footer: {
            Text("Use this address to subscribe or forward newsletters to Inkling. They arrive when your account syncs.")
        }
        .listRowBackground(Color(palette.surface))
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
