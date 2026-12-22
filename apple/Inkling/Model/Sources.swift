#if os(iOS)
import Foundation
import InklingCore
import Observation

private actor SourceWriter {
    private var written = 0

    func save(_ catalog: SourceCatalog, at folder: URL, revision: Int) throws {
        guard revision > written else { return }
        try catalog.save(at: folder)
        written = revision
    }
}

@Observable
final class Sources {
    private(set) var catalog: SourceCatalog
    private(set) var working: String?
    private(set) var status = ""
    private(set) var problem: String?
    private(set) var unavailable = false
    @ObservationIgnored weak var shelf: Shelf?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var lastAutomatic: Date?
    private let writer = SourceWriter()
    private let folder: URL
    private let credentials = SourceCredentials()
    private let importer: SourceImporter
    private let session: URLSession

    init(folder: URL, library: Library) {
        self.folder = folder
        session = SourceNetwork.session()
        var transport = SourceNetwork.transport(in: session)
        var images: any Fetcher = ImportPictures(session: session)
        #if targetEnvironment(simulator)
        if let fixtures = SourceFixtures(folder: folder) {
            transport = { try fixtures.respond($0) }
            images = fixtures
            try? credentials.save("fixture", id: SourceKind.readwise.rawValue)
        }
        #endif
        let initial: SourceCatalog
        do { initial = try SourceCatalog.load(at: folder) }
        catch {
            initial = SourceCatalog()
            unavailable = true
            problem = "Couldn’t open your sources. Your saved copies are still in Inkling."
        }
        catalog = initial
        importer = SourceImporter(library: library, send: transport, pictures: images,
                                  indexed: Set(initial.destinations.keys))
        if !unavailable { updateShareDestination() }
    }

    deinit { session.invalidateAndCancel() }

    var busy: Bool { working != nil || unavailable }
    var markCount: Int { catalog.notebooks.values.reduce(0) { $0 + $1.marks.count } }

    func connection(_ id: String) -> SourceConnection? { catalog.connections.first { $0.id == id } }

    func routesToLibrary(_ item: Item) -> Bool {
        let kind: SourceKind = item.newsletter ? .newsletters : item.inbox ? .feeds : item.kind == .article ? .share : .files
        let destination = catalog.destinations[item.id] ?? (item.inbox ? catalog.defaults[kind.rawValue] : nil) ?? .automatic
        switch destination {
        case .automatic: return item.kind != .article && !item.inbox
        case .library: return true
        case .inbox: return false
        }
    }

    func routeNew(_ id: String, from kind: SourceKind) {
        guard !unavailable, let route = catalog.defaults[kind.rawValue], route != .automatic,
              catalog.destinations[id] == nil else { return }
        catalog.destinations[id] = route
        scheduleSave()
    }

    func defaultRoute(_ kind: SourceKind) -> SourceDestination {
        catalog.defaults[kind.rawValue] ?? .automatic
    }

    func setDefault(_ route: SourceDestination, for kind: SourceKind) {
        catalog.defaults[kind.rawValue] = route
        if kind == .newsletters || kind == .feeds { shelf?.reload() }
        if kind == .share { updateShareDestination() }
        scheduleSave()
    }

    private func updateShareDestination() {
        let env = ProcessInfo.processInfo.environment
        guard env["INKLING_DATA_DIR"] == nil ||
                (Bundle.main.bundleIdentifier == "com.tobygodat.inkling.native.snaps" && env["INKLING_TEST_SHARE"] == "1") else { return }
        SharedArticleQueue.savesToLibrary = defaultRoute(.share) == .library
    }

    func configure(_ source: SourceConnection) {
        guard let index = catalog.connections.firstIndex(where: { $0.id == source.id }) else { return }
        catalog.connections[index].automatic = source.automatic
        catalog.connections[index].destination = source.destination
        catalog.connections[index].sendProgress = source.sendProgress
        scheduleSave()
    }

    func disconnect(_ source: SourceConnection) async throws {
        guard !busy else { throw SourceFailure("Finish the import first.") }
        if source.kind.needsToken { try credentials.remove(source.id) }
        catalog.connections.removeAll { $0.id == source.id }
        try await persist()
    }

    private func persist() async throws {
        guard !unavailable else { throw SourceFailure("Couldn’t open the saved sources.") }
        revision += 1
        try await writer.save(catalog, at: folder, revision: revision)
    }

    private func scheduleSave() {
        Task {
            do { try await persist() }
            catch { problem = "Couldn’t save these source settings." }
        }
    }

    func connect(_ candidate: SourceConnection, token: String, feedKind: SubscriptionFeed.Kind? = nil,
                 bookmarks: [SourceEntry]? = nil) async throws {
        guard !busy else { throw SourceFailure("Another import is running.") }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.kind.needsToken &&
            (secret.isEmpty || secret.contains(where: { $0.isWhitespace || $0.isNewline || !$0.isASCII })) {
            throw SourceFailure("Enter an access token without spaces.")
        }
        working = candidate.id
        status = "Checking \(candidate.name)…"
        problem = nil
        var source = candidate
        do {
            let first: SourcePage
            if let bookmarks {
                guard !bookmarks.isEmpty else { throw SourceFailure("There are no web links in this file.") }
                first = SourcePage(entries: bookmarks)
            } else if let feedKind {
                let result = try await importer.subscription(candidate.address ?? "", kind: feedKind)
                var name = result.name
                if source.kind == .lessWrong {
                    switch feedKind {
                    case .curated: name = "LessWrong · Curated"
                    case .frontpage: name = "LessWrong · Frontpage"
                    default:
                        let slug = (candidate.address ?? "").split(separator: "/").last.map(String.init) ?? ""
                        name = "LessWrong · " + slug.replacingOccurrences(of: "-", with: " ").capitalized
                    }
                }
                source = SourceConnection(kind: source.kind, name: name, address: result.address.absoluteString,
                                          destination: candidate.destination)
                source.automatic = candidate.automatic
                first = SourcePage(entries: result.entries)
            } else {
                first = try await importer.page(for: source, token: secret)
            }
            try Task.checkCancellation()
            if source.kind.subscription && connection(source.id) != nil { throw SourceFailure("You already follow this feed.") }
            if source.kind.needsToken { try credentials.save(secret, id: source.id) }
            catalog.connections.removeAll { $0.id == source.id }
            catalog.connections.insert(source, at: 0)
            try await persist()
            working = source.id
            status = "Importing \(source.name)…"
            let configured = source
            task = Task { [weak self] in
                guard let self else { return }
                defer { finish() }
                await update(configured, first: first)
            }
        } catch {
            finish()
            throw error
        }
    }

    func refresh(_ id: String? = nil, automatically: Bool = false) async {
        guard !busy else { return }
        if automatically {
            if let lastAutomatic, Date().timeIntervalSince(lastAutomatic) < 30 { return }
            lastAutomatic = .now
        }
        let list = catalog.connections.filter { source in
            source.kind.refreshable && (id == nil || id == source.id) && (!automatically || source.automatic)
        }
        guard let first = list.first else { return }
        problem = nil
        working = first.id
        let operation = Task { [weak self] in
            guard let self else { return }
            defer { finish() }
            for source in list {
                if Task.isCancelled { break }
                working = source.id
                await update(source, retryMissing: !automatically)
            }
        }
        task = operation
        await operation.value
    }

    func stop() { task?.cancel() }

    private func finish() {
        status = ""
        working = nil
        task = nil
    }

    private func update(_ source: SourceConnection, first: SourcePage? = nil, retryMissing: Bool = false) async {
        guard let shelf else { return }
        let started = Date.now.addingTimeInterval(-2)
        let documentsStarted = source.documents?.started ?? started
        let marksStarted = source.highlights?.started ?? started
        var updated = source
        var added = 0, inspected = 0, skipped = 0
        var missing = source.retryReaderIDs ?? []
        var remaining = missing
        var issues: [String] = []
        var dirty = false
        var changed = false
        var firstFailure: String?
        let loader = importer
        status = "Checking \(source.name)…"

        func checkpoint() async throws {
            if source.kind == .readwise { updated.retryReaderIDs = missing.isEmpty ? nil : missing }
            if let index = catalog.connections.firstIndex(where: { $0.id == source.id }) {
                let settings = catalog.connections[index]
                updated.destination = settings.destination
                updated.automatic = settings.automatic
                updated.sendProgress = settings.sendProgress
                catalog.connections[index] = updated
            }
            try await persist()
            if dirty { shelf.reloadImportedItems(); dirty = false }
        }

        func accept(_ entry: SourceEntry, token: String) async throws {
            try Task.checkCancellation()
            inspected += 1
            status = "\(source.name) · \(inspected) checked · \(added) new"
            remaining.remove(entry.id)
            catalog.collect(entry, from: source)
            let key = catalog.key(entry, from: source)
            let prior = catalog.references[key]
            do {
                let result = try await loader.bringIn(entry, from: source, token: token,
                                                      previous: prior, reading: shelf.readingID == prior?.itemID)
                if result.added { added += 1 }
                if result.added || shelf.item(result.id)?.progress != result.progress { dirty = true; changed = true }
                catalog.record(result, entry: entry, from: updated)
                missing.remove(entry.id)
            } catch {
                try Task.checkCancellation()
                if source.kind == .readwise { missing.insert(entry.id) }
                else { skipped += 1 }
                if firstFailure == nil {
                    firstFailure = String(entry.title.prefix(65)) + " — " + Self.explain(error)
                }
            }
            if inspected.isMultiple(of: 20) { try await checkpoint() }
        }

        do {
            let token = try source.kind.needsToken ? credentials.token(source.id) : ""
            if source.sendProgress {
                let failed = try await writeProgress(source, token: token, shelf: shelf)
                if failed > 0 { issues.append("Couldn’t send progress for \(failed) \(failed == 1 ? "item" : "items"). Refresh to retry.") }
            }
            let pages = SourcePages { cursor in
                if let first, cursor == nil { return first }
                return try await loader.page(for: source, token: token, cursor: cursor)
            }
            for try await page in pages {
                for entry in page.entries { try await accept(entry, token: token) }
                if source.kind == .readwise {
                    updated.documents = page.next.map { SourceCheckpoint(next: $0, started: documentsStarted) }
                }
                if page.next == nil && skipped == 0 { updated.since = documentsStarted }
                try await checkpoint()
            }
            // An expired file link must not make every foreground refresh
            // repeat the full import. Retry individual documents on demand.
            if retryMissing && source.kind == .readwise {
                for id in remaining.sorted() {
                    try Task.checkCancellation()
                    if let entry = try await loader.retryReaderDocument(id, token: token) {
                        try await accept(entry, token: token)
                    } else {
                        missing.remove(id)
                    }
                }
            }
        } catch {
            issues.append(Self.explain(error))
        }
        let count = skipped + missing.count
        if count > 0 {
            let advice = firstFailure ?? "Refresh to retry."
            issues.append("\(count) \(count == 1 ? "item" : "items") unavailable. \(advice)")
        }

        if !Task.isCancelled && source.kind == .readwise {
            do {
                let token = try credentials.token(source.id)
                status = "Collecting Readwise highlights…"
                for try await page in SourcePages({ cursor in
                    try await loader.page(for: source, token: token, marks: true, cursor: cursor)
                }) {
                    for entry in page.entries { catalog.collect(entry, from: source) }
                    updated.highlights = page.next.map { SourceCheckpoint(next: $0, started: marksStarted) }
                    if page.next == nil { updated.marksSince = marksStarted }
                    try await checkpoint()
                }
            } catch {
                issues.append("Highlights — " + Self.explain(error))
            }
        }
        updated.lastAdded = added
        updated.lastCheck = .now
        if Task.isCancelled { issues = ["Import stopped. Your saved copies are still here."] }
        updated.problem = issues.isEmpty ? nil : issues.joined(separator: "\n")
        do { try await checkpoint() }
        catch { problem = "Your source history couldn’t be saved. Check the space on this iPhone." }
        if dirty { shelf.reloadImportedItems() }
        if changed { shelf.account.syncSoon() }
    }

    private func writeProgress(_ source: SourceConnection, token: String, shelf: Shelf) async throws -> Int {
        var failed = 0
        for (key, reference) in catalog.references where reference.connection == source.id {
            try Task.checkCancellation()
            guard connection(source.id)?.sendProgress == true else { break }
            guard let id = reference.readerID, let item = shelf.item(reference.itemID),
                  abs(reference.progress - item.progress) >= 0.001, item.id != shelf.readingID else { continue }
            do {
                try await importer.push(item.progress, id: id, source: source, token: token)
                catalog.references[key]?.progress = item.progress
            } catch {
                try Task.checkCancellation()
                failed += 1
                if error is URLError || error is SourceFailure { break }
            }
        }
        return failed
    }

    static func explain(_ error: Error) -> String {
        if error is CancellationError { return "Import stopped." }
        if let error = error as? SourceFailure { return error.localizedDescription }
        if error is ReadwiseSource.Error { return "Readwise couldn’t supply this item. Check access and try again." }
        if error is NotionSource.Error { return "Check the Notion database link and the integration’s access." }
        if error is RaindropSource.Error { return "Couldn’t read your Raindrop bookmarks. Check the token." }
        if error is URLError { return "Couldn’t reach this source. Check your connection and try again." }
        if error is InklingError { return "There was no readable copy to save." }
        return "Couldn’t complete the import. Please try again."
    }
}
#endif
