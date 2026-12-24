import Foundation
import InklingCore
import Observation
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The library as the screens see it: every item, the sections made from them, and the calls that
/// change them. Every call into Rust that touches the disk runs off the main thread.
@Observable
final class Shelf {
    let folder: URL
    /// Where book/article assets and pictures live on disk (`library.folder()`), cached once at init.
    let libraryFolder: URL
    /// The library and the documents. Reading them never waits on the writes queued here: what the
    /// screens show is kept in memory, and the calls that read the disk wait off the main thread.
    var library: Library { libraryStore }
    var documents: DocumentStore { documentStore }
    private let libraryStore: Library
    private let documentStore: DocumentStore
    let looks: Looks
    let ai: AiEngine
    let account: Account
    /// Ask and its one conversation.
    let asker: Asker
    /// Fetches saved pages and their pictures.
    let session: URLSession
    private(set) var items: [Item]
    /// Precomputed section lists and O(1) id index so SwiftUI body passes never filter or sort.
    private(set) var inbox: [Item] = []
    private(set) var books: [Item] = []
    private(set) var archive: [Item] = []
    #if os(iOS)
    var lastArchiveID: String?
    #endif
    @ObservationIgnored private var itemsById: [String: Item] = [:]
    /// Precomputed tone palettes so SwiftUI body passes make zero Rust FFI calls for colors.
    @ObservationIgnored private let palettes: [Tone: Palette]
    /// Cached highlights per item and total count so Profile never reads highlight files in `body`.
    private(set) var cachedHighlights: [(item: Item, passages: [Passage])] = []
    private(set) var totalHighlightCount: Int = 0
    /// Every item's highlights by its id: the one copy every open reader of the item draws and
    /// changes, so two readers of one book never keep highlights the other has lost.
    private(set) var highlightsByItem: [String: [Passage]] = [:]
    /// While a refresh reads, the highlights of each item asked for, read from its file once.
    @ObservationIgnored private var readWhileRefreshing: [String: [Passage]] = [:]
    /// Bumped by each refresh and each kept highlight, so a refresh that read the disk before a
    /// highlight was kept never overwrites it.
    @ObservationIgnored private var highlightsGeneration: UInt64 = 0
    @ObservationIgnored private var latestHighlightsRefresh: UInt64 = 0
    /// Refreshes still reading, while which one item's highlights are read from its file.
    @ObservationIgnored private var highlightsRefreshing = 0
    /// Cached so Ask's composer makes no FFI calls per keystroke.
    private(set) var currentProvider: AiProvider
    /// In-memory LRU cache of opened books and rendered text so re-opening recent items is instant.
    @ObservationIgnored let readerCache = ReaderCache()
    /// The writer's documents, newest first.
    private(set) var docs: [DocInfo]
    /// How reading looks, kept in `settings.json`.
    private(set) var look: Look {
        didSet { if density != look.density { density = look.density } }
    }
    /// The lists' density, apart from `look` so a new paper doesn't redraw every row.
    private(set) var density: ListDensity
    #if os(iOS)
    let profilePhoto: ProfilePhoto
    let sharedInbox = SharedInbox()
    let sources: Sources
    var readingID: String? { readingOwner?.item.id }
    var archivedLibrary: [Item] { archive.filter { $0.kind != .article || sources.routesToLibrary($0) } }
    var restoringArticles: Set<String> = []
    private(set) var history = ReadingHistory()
    private(set) var historyUnavailable = false
    @ObservationIgnored private var readingSession: ReadingSession?
    @ObservationIgnored private weak var readingOwner: ReaderModel?
    var foreground = false {
        didSet { if !foreground { stopReading() } }
    }

    /// Keep Home independent by default for people who already read on a custom paper.
    var matchReadingPaper = UserDefaults.standard.bool(forKey: "inkling.matchReadingPaper") {
        didSet { UserDefaults.standard.set(matchReadingPaper, forKey: "inkling.matchReadingPaper") }
    }

    var homePaper: Palette? {
        guard matchReadingPaper else { return nil }
        switch look.tone {
        case .light, .dark: return nil
        default: return palette(for: look.tone)
        }
    }

    var homeScheme: ColorScheme? {
        homePaper.map { $0.isDark ? .dark : .light }
    }
    #endif
    /// How writing looks, kept in `settings.json`.
    private(set) var writingLook: Look
    /// The document currently open in `WritingView`, so sync flushes it before fetching and reloads it if updated.
    @ObservationIgnored weak var activeWriter: WritingModel?
    /// The document removed last, held until the next action for Undo. Its text is read on the
    /// write queue just before the removal, so it holds every save queued before it.
    private var deletedDoc: (info: DocInfo, text: DeletedText)?
    @ObservationIgnored var finishingArticles = false
    /// A failure to show the reader or writer, in Rust's own words.
    var failure: String?
    @ObservationIgnored private var places: [String: (chapter: Int, fraction: Double)] = [:]
    @ObservationIgnored private var keepUntil: ContinuousClock.Instant = .now
    @ObservationIgnored private var keeping: Task<Void, Never>?
    @ObservationIgnored private var excerptCache: [String: (changedMs: UInt64, excerpt: String?)] = [:]
    @ObservationIgnored private var docChangedMs: [String: UInt64] = [:]
    @ObservationIgnored private var warmingExcerpts = false
    @ObservationIgnored private var excerptsStale = false
    /// Bumped as excerpts read off the main thread land, so the documents list shows them.
    private(set) var excerptVersion = 0
    /// Look writes, one after another off the main thread, and which is newest.
    @ObservationIgnored private var lookSaving: Task<Void, Never>?
    @ObservationIgnored private var lookGeneration: UInt64 = 0
    /// Every write to the library and the documents, one after another off the main thread.
    nonisolated private static let writes = DispatchQueue(label: "inkling.writes", qos: .userInitiated)
    /// Writes queued here and writes known kept, so a read on the main thread waits only while
    /// one is still on its way.
    @ObservationIgnored private var queuedWrites: UInt64 = 0
    @ObservationIgnored private var keptWrites: UInt64 = 0
    /// Writes of the last open document, one after another off the main thread.
    private static let lastOpenQueue = DispatchQueue(label: "inkling.last-open", qos: .utility)
    /// The last open document as last set here, so a read never waits on a write still queued.
    @ObservationIgnored private var lastOpenSet: String??

    init(folder: URL, session: URLSession = .shared, fakeServer: URL? = nil) throws {
        self.folder = folder
        self.session = session
        // Another shelf on this folder may still be writing what this one opens.
        Self.writesLanded()
        libraryStore = try Library.open(data: folder.path)
        #if os(iOS)
        profilePhoto = ProfilePhoto(folder: folder)
        sources = Sources(folder: folder, library: libraryStore)
        // A history read failure must neither prevent opening the library nor
        // replace a previously recorded history with an empty one.
        do { history = try ReadingHistory.load(from: folder) }
        catch { historyUnavailable = true }
        #endif
        libraryFolder = URL(filePath: libraryStore.folder())
        looks = Looks.open(data: folder.path)
        documentStore = try DocumentStore.open(data: folder.path)
        ai = AiEngine.open(data: folder.path)
        let tones: [Tone] = [.light, .dark, .paper, .sepia, .sage, .dusk, .night]
        var table: [Tone: Palette] = [:]
        for tone in tones { table[tone] = Palette(looks.colors(tone: tone)) }
        palettes = table
        currentProvider = ai.provider()
        #if os(macOS)
        let deviceKind = "mac"
        #else
        let deviceKind = "phone"
        #endif
        let syncClient = if let fakeServer {
            SyncClient.openFake(data: folder.path, deviceKind: deviceKind, serverFile: fakeServer.path)
        } else {
            SyncClient.open(data: folder.path, deviceKind: deviceKind)
        }
        account = Account(client: syncClient)
        asker = Asker(folder: folder, ai: ai)
        let reading = looks.reading()
        look = reading
        density = reading.density
        writingLook = looks.writing()
        items = libraryStore.items()
        docs = documentStore.list()
        rebuildIndexes()
        indexDocs()
        // Read off the main thread, so launch never waits on every item's highlight file. Until it
        // lands, `highlights(_:)` reads the one item asked for from its file.
        refreshHighlightsCache()
        account.attach(shelf: self)
        #if os(iOS)
        sources.shelf = self
        #endif
        asker.shelf = self
        warmThumbnails()
        warmDocumentExcerpts()
    }

    /// The data folder core names: `INKLING_DATA_DIR` when set, as every headless run sets it, else
    /// `~/Library/Application Support/Inkling`, inside the app's own container on iPhone.
    static func launch() -> Shelf {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(filePath: dataFolder(), directoryHint: .isDirectory)
        do {
            let shelf = try Shelf(folder: folder)
            if let demo = environment["INKLING_DEMO"] {
                if shelf.items.isEmpty {
                    Demo.seed(shelf.library, from: URL(filePath: demo), books: environment["INKLING_FIXTURES"].map { URL(filePath: $0) })
                    shelf.reload()
                }
                if shelf.docs.isEmpty {
                    Demo.seedDocuments(shelf.documents)
                    shelf.reloadDocuments()
                }
            }
            return shelf
        } catch {
            fatalError("The library in \(folder.path) couldn’t be opened: \(error)")
        }
    }

    /// Cached palette lookup (zero FFI calls in SwiftUI `body`).
    func palette(for tone: Tone) -> Palette {
        palettes[tone] ?? Palette(looks.colors(tone: tone))
    }

    func chromePalette(_ scheme: ColorScheme) -> Palette {
        #if os(iOS)
        if let homePaper { return homePaper }
        #endif
        return palette(for: scheme == .dark ? .dark : .light)
    }

    func setProvider(_ provider: AiProvider) {
        try? ai.setProvider(provider: provider)
        currentProvider = provider
    }

    /// What `filter` shows of the Inbox, or of `some` of it.
    func inbox(_ filter: InboxFilter, of some: [Item]? = nil) -> [Item] {
        let items = some ?? inbox
        return switch filter {
        case .all: items
        #if os(iOS)
        case .inProgress: items.filter(\.inProgress)
        #endif
        case .saved: items.filter { channel(of: $0) == nil }
        case .newsletters: items.filter { channel(of: $0) == .newsletter }
        case .feeds: items.filter { channel(of: $0) == .feed }
        }
    }

    private func channel(of item: Item) -> SourceChannel? {
        #if os(iOS)
        if let source = sources.catalog.channels[item.id] { return source }
        #endif
        return item.inbox ? (item.newsletter ? .newsletter : .feed) : nil
    }

    /// Every highlight, grouped by its item, the item read last first (served from memory cache).
    func allHighlights() -> [(item: Item, passages: [Passage])] {
        cachedHighlights
    }

    func item(_ id: String?) -> Item? {
        id.flatMap { itemsById[$0] }
    }

    #if os(iOS)
    func isArchived(_ id: String) -> Bool {
        // The fast ID index is unobserved so a position update doesn't
        // rebuild a mounted reader. Its archive button tracks membership.
        access(keyPath: \.archive)
        return (itemsById[id]?.archived ?? 0) > 0
    }
    #endif

    func count(_ section: Section) -> Int? {
        switch section {
        case .inbox: inbox.count
        case .library: books.count
        case .writing: docs.count
        case .profile: nil
        }
    }

    func reload() {
        reloadImportedItems()
        refreshHighlightsCache()
    }

    /// Provider notes live in their own notebooks. There's no need to reopen
    /// every book's local highlights after each batch of new items.
    func reloadImportedItems() {
        landQueuedWrites()
        items = library.items()
        rebuildIndexes()
        warmThumbnails()
    }

    private func rebuildIndexes() {
        var nextInbox: [Item] = []
        var nextBooks: [Item] = []
        var archivedWithIndex: [(offset: Int, item: Item)] = []
        var byId: [String: Item] = Dictionary(minimumCapacity: items.count)
        for (offset, item) in items.enumerated() {
            byId[item.id] = item
            #if os(iOS)
            let belongsInLibrary = sources.routesToLibrary(item)
            #else
            let belongsInLibrary = item.kind != .article && !item.inbox
            #endif
            if item.archived > 0 {
                archivedWithIndex.append((offset, item))
            } else if !belongsInLibrary {
                nextInbox.append(item)
            } else {
                nextBooks.append(item)
            }
        }
        inbox = nextInbox
        books = nextBooks
        archive = archivedWithIndex
            .sorted { ($0.item.archived, -$0.offset) > ($1.item.archived, -$1.offset) }
            .map(\.item)
        itemsById = byId
    }

    private func refreshHighlightsCache() {
        highlightsGeneration &+= 1
        let generation = highlightsGeneration
        latestHighlightsRefresh = generation
        highlightsRefreshing += 1
        readWhileRefreshing = [:]
        let items = items
        let library = libraryStore
        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                Self.writesLanded()
                return Self.loadHighlights(items, from: library)
            }.value
            guard let self else { return }
            self.highlightsRefreshing -= 1
            if self.highlightsRefreshing == 0 { self.readWhileRefreshing = [:] }
            guard generation == self.highlightsGeneration else {
                // A highlight was kept while this read ran; read again so neither is lost.
                if generation == self.latestHighlightsRefresh { self.refreshHighlightsCache() }
                return
            }
            self.applyHighlights(loaded)
        }
    }

    nonisolated private static func loadHighlights(_ items: [Item], from library: Library) -> [String: [Passage]] {
        var byItem: [String: [Passage]] = [:]
        for item in items {
            let passages = library.highlights(id: item.id)
            if !passages.isEmpty { byItem[item.id] = passages }
        }
        return byItem
    }

    private func applyHighlights(_ byItem: [String: [Passage]]) {
        highlightsByItem = byItem
        publishHighlights()
    }

    private func publishHighlights() {
        let grouped = items
            .compactMap { item in highlightsByItem[item.id].map { (item: item, passages: $0) } }
            .sorted { $0.item.opened > $1.item.opened }
        cachedHighlights = grouped
        totalHighlightCount = grouped.reduce(0) { $0 + $1.passages.count }
    }

    private func warmThumbnails() {
        Thumbnails.warm(items.flatMap { [$0.cover, $0.icon].compactMap(\.self) })
    }

    private func indexDocs() {
        docChangedMs = Dictionary(docs.map { ($0.id, $0.changedMs) }, uniquingKeysWith: { first, _ in first })
    }

    /// Reads the excerpts not yet cached off the main thread. A call while a read runs is picked
    /// up once it lands.
    private func warmDocumentExcerpts() {
        guard !warmingExcerpts else {
            excerptsStale = true
            return
        }
        let missing = docs.filter { excerptCache[$0.id]?.changedMs != $0.changedMs }
        guard !missing.isEmpty else { return }
        warmingExcerpts = true
        let documents = documentStore
        Task { [weak self] in
            let parsed = await Task.detached(priority: .utility) {
                Self.writesLanded()
                return missing.map { doc -> (id: String, changedMs: UInt64, excerpt: String?) in
                    let text = (try? documents.read(id: doc.id)) ?? ""
                    return (doc.id, doc.changedMs, Self.extractExcerpt(from: text))
                }
            }.value
            guard let self else { return }
            for entry in parsed {
                self.excerptCache[entry.id] = (entry.changedMs, entry.excerpt)
            }
            self.warmingExcerpts = false
            self.excerptVersion += 1
            if self.excerptsStale {
                self.excerptsStale = false
                self.warmDocumentExcerpts()
            }
        }
    }

    // MARK: - Documents

    var canUndoDeleteDocument: Bool { deletedDoc != nil }

    func reloadDocuments() {
        landQueuedWrites()
        docs = documents.list()
        indexDocs()
        warmDocumentExcerpts()
    }

    func lastOpenDocumentId() -> String? {
        lastOpenSet ?? documents.lastOpen()
    }

    func setLastOpenDocument(_ id: String?) {
        guard lastOpenSet != .some(id) else { return }
        lastOpenSet = .some(id)
        let documents = documents
        Self.lastOpenQueue.async { try? documents.setLastOpen(id: id) }
    }

    func readDocument(_ id: String) throws -> String {
        landQueuedWrites()
        return try documents.read(id: id)
    }

    /// Shows the edit in the list at once and writes it off the main thread. `onResult` runs on
    /// the main actor once the write is kept, or failed, on disk.
    func saveDocument(
        id: String,
        text: String,
        triggerSync: Bool = true,
        onResult: (@MainActor @Sendable (Result<DocInfo, any Error>) -> Void)? = nil
    ) throws {
        let saved = DocInfo(id: id, title: documentTitle(text: text), changedMs: UInt64(Date().timeIntervalSince1970 * 1000))
        docs.removeAll { $0.id == id }
        docs.insert(saved, at: 0)
        indexDocs()
        let documents = documentStore
        write { try documents.write(id: id, text: text) } settled: { message in
            let result: Result<DocInfo, any Error> = if let message { .failure(SaveError(message)) } else { .success(saved) }
            onResult?(result)
        } landed: { shelf in
            if triggerSync { shelf.account.syncSoon() }
        }
        warmDocumentExcerpts()
    }

    /// Shows the new, empty document at once and writes it off the main thread.
    func createDocument() -> String {
        deletedDoc = nil
        let id = documents.newId()
        docs.insert(DocInfo(id: id, title: "", changedMs: UInt64(Date().timeIntervalSince1970 * 1000)), at: 0)
        indexDocs()
        let documents = documentStore
        write { try documents.write(id: id, text: "") }
        setLastOpenDocument(id)
        return id
    }

    func deleteDocument(_ doc: DocInfo) {
        let text = DeletedText()
        deletedDoc = (doc, text)
        withAnimation(Self.reduceMotion ? nil : InklingMotion.place) {
            docs.removeAll { $0.id == doc.id }
            indexDocs()
        }
        let documents = documentStore
        write {
            let original = try documents.read(id: doc.id)
            try documents.remove(id: doc.id)
            text.value = original
        } settled: { [weak self] error in
            if error != nil, self?.deletedDoc?.text === text { self?.deletedDoc = nil }
        } landed: { $0.account.syncSoon() }
    }

    func undoDeleteDocument() -> String? {
        guard let removed = deletedDoc else { return nil }
        deletedDoc = nil
        withAnimation(Self.reduceMotion ? nil : InklingMotion.place) {
            docs.removeAll { $0.id == removed.info.id }
            let at = docs.firstIndex { $0.changedMs < removed.info.changedMs } ?? docs.endIndex
            docs.insert(removed.info, at: at)
            indexDocs()
        }
        let documents = documentStore
        let info = removed.info
        let text = removed.text
        write {
            // Undo can be queued before the delete has finished or failed.
            guard let original = text.value else { return }
            try documents.restore(id: info.id, text: original, changedMs: info.changedMs)
        } landed: { $0.account.syncSoon() }
        warmDocumentExcerpts()
        return removed.info.id
    }

    /// The first non-empty body line after the title, stripped of Markdown marks for the list row.
    /// Cached by `(id, changedMs)` so scrolling the document list never reads Markdown files off
    /// disk: a miss shows the last excerpt kept, or none, until the read off the main thread lands.
    func documentExcerpt(_ id: String) -> String? {
        _ = excerptVersion
        let cached = excerptCache[id]
        if cached?.changedMs != docChangedMs[id] { warmDocumentExcerpts() }
        return cached?.excerpt ?? nil
    }

    nonisolated private static func extractExcerpt(from text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else { return nil }
        let raw = lines[1]
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "#>- "))
        return raw.isEmpty ? nil : raw
    }

    /// Moves the item between its list and the Archive at once and writes it off the main thread.
    func setArchived(_ item: Item, _ archived: Bool) {
        if let at = items.firstIndex(where: { $0.id == item.id }), (items[at].archived > 0) != archived {
            withAnimation(Self.reduceMotion ? nil : InklingMotion.place) {
                items[at].archived = archived ? UInt64(Date().timeIntervalSince1970) : 0
                rebuildIndexes()
                #if os(iOS)
                if archived { lastArchiveID = item.id }
                else if lastArchiveID == item.id { lastArchiveID = nil }
                #endif
            }
        }
        let library = libraryStore
        write { try library.setArchived(id: item.id, archived: archived) } landed: { $0.account.syncSoon() }
    }

    /// Moves the item in or out of the Inbox at once and writes it off the main thread.
    func setInbox(_ item: Item, _ inbox: Bool) {
        if let at = items.firstIndex(where: { $0.id == item.id }), items[at].inbox != inbox {
            withAnimation(Self.reduceMotion ? nil : InklingMotion.place) {
                items[at].inbox = inbox
                rebuildIndexes()
            }
        }
        let library = libraryStore
        write { try library.setInbox(id: item.id, inbox: inbox) } landed: { $0.account.syncSoon() }
    }

    /// Adds an EPUB or a PDF the reader picked. A file outside the app's sandbox is read inside
    /// its security scope.
    func addBook(at url: URL) async {
        let library = library
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let saved = try await Self.offMain { try library.addFile(path: url.path) }
            if let old = item(saved.id), old.chapters != saved.chapters || old.words != saved.words { readerCache.discard(saved.id) }
            #if os(iOS)
            if item(saved.id) == nil { sources.routeNew(saved.id, from: .files) }
            #endif
            withAnimation(Self.reduceMotion ? nil : InklingMotion.place) { reload() }
            account.syncSoon()
        } catch {
            failure = Self.words(error)
        }
    }

    /// Fetches the page at `link` and saves it as an article, its pictures fetched over http(s).
    func save(link: String, shared: Bool = false) async throws -> Item {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text.contains("://") ? text : "https://\(text)"),
              url.scheme == "https" || url.scheme == "http", url.host() != nil else {
            throw SaveError("“\(text)” isn’t a web address.")
        }
        let page = try await ArticlePage.load(url, session: session)
        return try await save(page: page, shared: shared)
    }

    /// Saving from a preview reuses the exact HTML the reader just saw.
    func save(page: ArticlePage, shared: Bool = false) async throws -> Item {
        let library = library
        let pictures = PictureFetcher(session: session)
        do {
            let item = try await Self.offMain {
                let original = page.url.absoluteString
                let cleaned = SourceAddress.cleaned(original)?.absoluteString ?? original
                let known = library.existingItem(id: articleIdentifier(url: original)) != nil
                let item = try library.saveArticle(url: known ? original : cleaned, html: page.html, fetcher: pictures)
                if item.archived > 0 { try library.setArchived(id: item.id, archived: false) }
                return item
            }
            if let old = self.item(item.id), old.words != item.words { readerCache.discard(item.id) }
            #if os(iOS)
            if shared && self.item(item.id) == nil { sources.routeNew(item.id, from: .share) }
            #endif
            withAnimation(Self.reduceMotion ? nil : InklingMotion.place) { reload() }
            account.syncSoon()
            return item
        } catch {
            throw SaveError(Self.words(error))
        }
    }

    func open(_ id: String) async throws -> Book {
        if let cached = readerCache.book(for: id) {
            let library = libraryStore
            write { try? library.opened(id: id) }
            return cached
        }
        let library = libraryStore
        let (book, read) = try await Self.offMain {
            let book = try library.book(id: id)
            try? library.opened(id: id)
            return (book, library.existingItem(id: id))
        }
        // An older parse was read again, which moved the place: the reader opens at the item's.
        if let old = item(id), let read, old.chapters != read.chapters || old.words != read.words { reloadImportedItems() }
        readerCache.store(book: book, for: id)
        return book
    }

    #if os(iOS)
    func startReading(_ reader: ReaderModel) {
        guard foreground, !historyUnavailable, readingOwner !== reader else { return }
        stopReading()
        readingOwner = reader
        readingSession = ReadingSession(item: reader.item.id)
    }

    func stopReading(_ reader: ReaderModel? = nil) {
        guard reader == nil || readingOwner === reader else { return }
        checkpoint()
        readingSession = nil
        readingOwner = nil
    }

    func checkpoint(interacted: Bool = false) {
        guard readingSession?.record(in: &history, interacted: interacted) == true, !interacted else { return }
        saveHistory()
    }

    func finishReading(_ id: String) {
        guard !historyUnavailable, readingOwner?.item.id == id, !history.day(.now).finished.contains(id) else { return }
        history.finish(id)
        saveHistory()
    }

    private func saveHistory() {
        let snapshot = history, folder = folder
        write { try snapshot.save(to: folder) }
    }
    #endif

    /// The latest place noted while scrolling, before it flushes to `items` and disk.
    func pendingPlace(for id: String) -> (chapter: Int, fraction: Double)? {
        places[id]
    }

    /// Notes the reader's place at once and keeps it once scrolling pauses. The items change only
    /// then: every view of the library reads them, and a change on each scrolled frame would
    /// redraw them all under the reader.
    func keepPlace(_ id: String, chapter: Int, fraction: Double) {
        places[id] = (chapter, fraction)
        keepUntil = ContinuousClock.now + .milliseconds(600)
        guard keeping == nil else { return }
        keeping = Task { [weak self] in
            while !Task.isCancelled {
                guard let remaining = self.map({ ContinuousClock.now.duration(to: $0.keepUntil) }) else { return }
                if remaining <= .zero { break }
                try? await Task.sleep(for: remaining)
            }
            guard let self, !Task.isCancelled else { return }
            self.keeping = nil
            self.flushPlaces(synchronously: false)
        }
    }

    /// Writes every place not yet kept synchronously (used on app backgrounding and in tests).
    func flushPlaces(triggerSync: Bool = true) {
        flushPlaces(synchronously: true, triggerSync: triggerSync)
    }

    /// Updates in-memory progress immediately and writes to disk asynchronously so popping the
    /// reader or switching tabs never stalls the main thread.
    func flushPlacesAsync(triggerSync: Bool = true) {
        flushPlaces(synchronously: false, triggerSync: triggerSync)
    }

    private func flushPlaces(synchronously: Bool, triggerSync: Bool = true) {
        keeping?.cancel()
        keeping = nil
        let batch = places
        places = [:]
        for (id, place) in batch {
            guard let at = items.firstIndex(where: { $0.id == id }) else { continue }
            var item = items[at]
            let chapter = UInt32(place.chapter)
            let fraction = Float(place.fraction)
            let chapters = max(Double(item.chapters), 1)
            let progress = Float(min(1, (Double(place.chapter) + place.fraction) / chapters))
            guard item.chapter != chapter || item.fraction != fraction || item.progress != progress else { continue }
            item.chapter = chapter
            item.fraction = fraction
            item.progress = progress
            items[at] = item
            replaceInSections(item)
        }
        guard !batch.isEmpty else {
            if synchronously { landQueuedWrites() }
            return
        }
        let library = libraryStore
        let write: @Sendable () -> Void = {
            for (id, place) in batch {
                try? library.setPosition(id: id, chapter: UInt32(place.chapter), fraction: Float(place.fraction))
            }
        }
        if synchronously {
            Self.writes.sync(execute: write)
            keptWrites = queuedWrites
        } else {
            self.write(write)
        }
        if triggerSync { account.syncSoon() }
    }

    /// Puts an item whose place moved back where it was, touching only the one list it is in, so
    /// the lists of tabs not on screen don't redraw on every pause in scrolling.
    private func replaceInSections(_ item: Item) {
        itemsById[item.id] = item
        if let at = inbox.firstIndex(where: { $0.id == item.id }) {
            inbox[at] = item
        } else if let at = books.firstIndex(where: { $0.id == item.id }) {
            books[at] = item
        } else if let at = archive.firstIndex(where: { $0.id == item.id }) {
            archive[at] = item
        }
    }

    private static var reduceMotion: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    /// An item's highlights from memory, or while a refresh after a sync is reading, from its file
    /// once. Either way a view that reads them redraws as they change.
    func highlights(_ id: String) -> [Passage] {
        let kept = highlightsByItem[id]
        guard highlightsRefreshing > 0 else { return kept ?? [] }
        if let read = readWhileRefreshing[id] { return read }
        landQueuedWrites()
        let read = libraryStore.highlights(id: id)
        readWhileRefreshing[id] = read
        return read
    }

    /// Keeps `passage` among the item's highlights in place of the ones it is drawn over.
    func addHighlight(_ passage: Passage, over overlapped: [Passage] = [], for id: String) {
        editHighlights(id, new: [passage], gone: overlapped)
    }

    func removeHighlight(_ passage: Passage, for id: String) {
        guard highlights(id).contains(passage) else { return }
        editHighlights(id, new: [], gone: [passage])
    }

    /// Changes an item's highlights in memory at once and writes the change, not the list, off the
    /// main thread: a sync may have brought highlights this list doesn't have yet.
    private func editHighlights(_ id: String, new: [Passage], gone: [Passage]) {
        var all = highlights(id).filter { !gone.contains($0) }
        all.append(contentsOf: new)
        all.sort { ($0.chapter, $0.start) < ($1.chapter, $1.start) }
        highlightsGeneration &+= 1
        highlightsByItem[id] = all.isEmpty ? nil : all
        if highlightsRefreshing > 0 { readWhileRefreshing[id] = all }
        publishHighlights()
        let library = libraryStore
        write { try library.editHighlights(id: id, new: new, gone: gone) } landed: { $0.account.syncSoon() }
    }

    /// Queues `work` after every write before it. `settled` runs on the main actor once it is
    /// kept or has failed, with the failure in words. A failure is shown and memory read back from
    /// disk; `landed` runs on the main actor once it is kept.
    private func write(
        _ work: @escaping @Sendable () throws -> Void,
        settled: (@MainActor @Sendable (String?) -> Void)? = nil,
        landed: @escaping @MainActor @Sendable (Shelf) -> Void = { _ in }
    ) {
        queuedWrites &+= 1
        let number = queuedWrites
        Self.writes.async {
            var message: String?
            do { try work() } catch { message = Shelf.words(error) }
            Task { @MainActor in
                self.keptWrites = max(self.keptWrites, number)
                settled?(message)
                if let message {
                    self.failure = message
                    self.reload()
                    self.reloadDocuments()
                } else {
                    landed(self)
                }
            }
        }
    }

    /// Waits for every write queued so far to be kept. Only for work off the main thread, a
    /// shelf opening a folder, and a flush on going to the background.
    nonisolated static func writesLanded() {
        writes.sync {}
    }

    /// Waits for the writes still on their way, so a read of the disk on the main thread sees
    /// them. Costs nothing when every write is kept, as it is almost always.
    private func landQueuedWrites() {
        guard queuedWrites > keptWrites else { return }
        Self.writesLanded()
        keptWrites = queuedWrites
    }

    /// Keeps reading's look: shown at once, then written off the main thread and shown again as
    /// core clamps it.
    func setLook(_ look: Look) {
        self.look = look
        saveLooks { try $0.setReading(look: look) }
    }

    /// Keeps writing's look: shown at once, then written off the main thread and shown again as
    /// core clamps it.
    func setWritingLook(_ look: Look) {
        writingLook = look
        saveLooks { try $0.setWriting(look: look) }
    }

    /// Waits for every look written so far to be kept.
    func looksSaved() async {
        await lookSaving?.value
    }

    private func saveLooks(_ write: @escaping @Sendable (Looks) throws -> Void) {
        lookGeneration &+= 1
        let generation = lookGeneration
        let previous = lookSaving
        let looks = looks
        lookSaving = Task { [weak self] in
            await previous?.value
            let (reading, writing, error) = await Task.detached(priority: .userInitiated) { () -> (Look, Look, String?) in
                var message: String?
                do { try write(looks) } catch { message = Shelf.words(error) }
                return (looks.reading(), looks.writing(), message)
            }.value
            guard let self else { return }
            if let error { self.failure = error }
            guard generation == self.lookGeneration else { return }
            if self.look != reading { self.look = reading }
            if self.writingLook != writing { self.writingLook = writing }
        }
    }

    /// The text laid out for `itemId` at this width and look, only when it is already in `palette`.
    func cachedRendered(itemId: String, width: CGFloat, look: Look, palette: Palette, scale: CGFloat = 0) -> Rendered? {
        readerCache.rendered(for: Self.layoutKey(itemId, width: width, look: look, scale: scale), palette: palette)
    }

    /// The text laid out for `itemId` at this width and look in whichever paper it was kept, so the
    /// caller can recolour it off the main thread rather than lay it out again.
    func cachedRenderedLayout(itemId: String, width: CGFloat, look: Look, scale: CGFloat = 0) -> (palette: Palette, rendered: Rendered)? {
        readerCache.rendered(for: Self.layoutKey(itemId, width: width, look: look, scale: scale))
    }

    func storeRendered(_ rendered: Rendered, itemId: String, width: CGFloat, look: Look, palette: Palette, scale: CGFloat = 0) {
        readerCache.store(rendered: rendered, for: Self.layoutKey(itemId, width: width, look: look, scale: scale), palette: palette)
    }

    private static func layoutKey(_ id: String, width: CGFloat, look: Look, scale: CGFloat) -> ReaderCache.LayoutKey {
        ReaderCache.LayoutKey(
            id: id,
            face: look.face,
            textSize: look.textSize,
            lineSpacing: look.lineSpacing,
            pageWidth: look.pageWidth,
            widthBucket: Int(width.rounded()),
            scaleBucket: Int((scale * 10).rounded())
        )
    }

    nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            writesLanded()
            return try work()
        }.value
    }

    nonisolated static func words(_ error: any Error) -> String {
        switch error {
        case let error as InklingError:
            switch error {
            case .Storage(let message), .Import(let message), .InvalidRequest(let message), .Keychain(let message), .Sync(let message): message
            case .MissingKey(let provider): "Add your \(provider) API key in Settings before asking."
            case .NotFound: "That item is no longer here."
            case .SignedOut: "The sign-in has ended. Sign in again."
            case .Cancelled: "The sign-in wasn’t finished."
            }
        case let error as SaveError: error.message
        default: error.localizedDescription
        }
    }
}

struct SaveError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// A removed document's text, read and restored on the write queue alone.
nonisolated final class DeletedText: @unchecked Sendable {
    var value: String?
}

extension Item {
    /// Minutes to read at 230 words a minute, or nil when the length isn't known.
    var minutes: Int? {
        words > 0 ? max(1, Int((Double(words) / 230).rounded())) : nil
    }

    /// Use the same time estimate beside an article and on its open page.
    func remainingTime(at fraction: Double) -> String? {
        guard let minutes else { return nil }
        let remaining = Int((Double(minutes) * (1 - fraction)).rounded(.up))
        return remaining > 0 ? "\(remaining) min left" : nil
    }

    var isFinished: Bool { progress >= 0.98 }
    var inProgress: Bool { progress > 0.005 && !isFinished }
}

/// Bounded in-memory LRU cache of opened `Book`s and `Rendered` documents so returning to a
/// recently read book or article opens immediately without re-reading disk or re-parsing Markdown.
/// Rendered text is kept by its layout alone, so trying paper tones on one book replaces its one
/// copy and never evicts another book's.
final class ReaderCache {
    /// Everything that shapes the laid-out text but its colours.
    struct LayoutKey: Hashable {
        let id: String
        let face: String
        let textSize: UInt16
        let lineSpacing: UInt16
        let pageWidth: UInt16
        let widthBucket: Int
        let scaleBucket: Int
    }

    private let maxBooks = 4
    private let maxRendered = 4
    private var books: [String: Book] = [:]
    private var bookOrder: [String] = []
    private var rendered: [LayoutKey: (palette: Palette, rendered: Rendered)] = [:]
    private var renderedOrder: [LayoutKey] = []
    /// Recent paper variants for the active layout so toggling Sepia / Night / Paper hits O(1).
    private var toneCacheLayout: LayoutKey?
    private var toneVariants: [(palette: Palette, rendered: Rendered)] = []
    #if os(iOS)
    private var memoryWarningObserver: (any NSObjectProtocol)?

    init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeAll() }
        }
    }

    /// Lets every book and laid-out text go, under memory pressure; the open reader keeps its own.
    private func removeAll() {
        books = [:]
        bookOrder = []
        rendered = [:]
        renderedOrder = []
        toneCacheLayout = nil
        toneVariants = []
    }
    #endif

    func discard(_ id: String) {
        books.removeValue(forKey: id)
        bookOrder.removeAll { $0 == id }
        rendered = rendered.filter { $0.key.id != id }
        renderedOrder.removeAll { $0.id == id }
        if toneCacheLayout?.id == id {
            toneCacheLayout = nil
            toneVariants = []
        }
    }

    func book(for id: String) -> Book? {
        guard let book = books[id] else { return nil }
        bookOrder.removeAll { $0 == id }
        bookOrder.append(id)
        return book
    }

    func store(book: Book, for id: String) {
        books[id] = book
        bookOrder.removeAll { $0 == id }
        bookOrder.append(id)
        while bookOrder.count > maxBooks {
            let oldest = bookOrder.removeFirst()
            books.removeValue(forKey: oldest)
        }
    }

    /// The text kept for this layout and the exact palette, checking recent tone variants first.
    func rendered(for layout: LayoutKey, palette: Palette) -> Rendered? {
        if toneCacheLayout == layout, let hit = toneVariants.first(where: { $0.palette == palette }) {
            touch(layout)
            return hit.rendered
        }
        guard let entry = rendered[layout], entry.palette == palette else { return nil }
        touch(layout)
        return entry.rendered
    }

    /// The text kept for this layout and the palette it is coloured in.
    func rendered(for layout: LayoutKey) -> (palette: Palette, rendered: Rendered)? {
        guard let entry = rendered[layout] else { return nil }
        touch(layout)
        return entry
    }

    func store(rendered value: Rendered, for layout: LayoutKey, palette: Palette) {
        rendered[layout] = (palette, value)
        if toneCacheLayout != layout {
            toneCacheLayout = layout
            toneVariants = []
        }
        toneVariants.removeAll { $0.palette == palette }
        toneVariants.append((palette, value))
        if toneVariants.count > 4 { toneVariants.removeFirst() }
        touch(layout)
        while renderedOrder.count > maxRendered {
            let oldest = renderedOrder.removeFirst()
            rendered.removeValue(forKey: oldest)
        }
    }

    private func touch(_ layout: LayoutKey) {
        renderedOrder.removeAll { $0 == layout }
        renderedOrder.append(layout)
    }
}
