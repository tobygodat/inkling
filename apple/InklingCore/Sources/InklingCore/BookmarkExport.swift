import CryptoKit
import Foundation

/// Parses bookmark and read-it-later exports (Instapaper/Raindrop/Pocket CSV, Netscape HTML
/// bookmarks, and plain URL lists) into deduplicated `SourceEntry` values without network or UI.
public nonisolated enum BookmarkExport {
    public nonisolated enum Error: Swift.Error, Sendable, Equatable {
        case tooLarge
        case invalidUTF8
    }

    public static let maxBytes = 25 * 1024 * 1024
    public static let maxEntries = 20_000

    private static let maxCSVColumns = 128
    private static let maxFieldBytes = 64 * 1024
    private static let maxURLLength = 4_096
    private static let maxTitleScalars = 512
    private static let maxCollectionScalars = 256
    private static let maxTagsPerEntry = 32
    private static let maxTagScalars = 64
    private static let maxNestingDepth = 64

    public static func parse(_ data: Data) throws -> [SourceEntry] {
        guard data.count <= maxBytes else { throw Error.tooLarge }

        let payload = stripUTF8BOM(data)
        guard let text = String(data: payload, encoding: .utf8) else { throw Error.invalidUTF8 }

        let utf8 = text.utf8
        let first = skipASCIIWhitespace(in: utf8, from: utf8.startIndex)
        guard first < utf8.endIndex else { return [] }

        var store = EntryStore()
        if utf8[first] == UInt8(ascii: "<") {
            parseHTML(utf8, from: first, into: &store)
        } else if let (delimiter, header, bodyStart) = detectCSVHeader(in: utf8) {
            parseCSV(utf8, from: bodyStart, delimiter: delimiter, header: header, into: &store)
        } else {
            parsePlainText(utf8, into: &store)
        }
        return store.entries
    }

    // MARK: - Storage & Deduplication

    private struct EntryStore {
        private(set) var entries: [SourceEntry] = []
        private var hasExplicitTitle: [Bool] = []
        private var indexByID: [String: Int] = [:]

        var isFull: Bool { entries.count >= BookmarkExport.maxEntries }

        mutating func add(
            rawURL: String,
            rawTitle: String?,
            collection: String?,
            tags: [String],
            archived: Bool
        ) {
            let trimmedURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedURL.isEmpty,
                  trimmedURL.utf8.count <= BookmarkExport.maxURLLength,
                  let article = SharedArticle(trimmedURL) else { return }

            let id = BookmarkExport.stableID(for: article.url)
            let cleanedTitle = rawTitle.flatMap { BookmarkExport.normalizeText($0, maxScalars: BookmarkExport.maxTitleScalars) }
            let explicit = cleanedTitle != nil
            let title = cleanedTitle ?? article.url.absoluteString
            let cleanedCollection = collection.flatMap {
                BookmarkExport.normalizeText($0, maxScalars: BookmarkExport.maxCollectionScalars)
            }
            let cleanedTags = BookmarkExport.normalizeTags(tags)

            if let existingIndex = indexByID[id] {
                var existing = entries[existingIndex]
                let upgradedTitle: String
                if !hasExplicitTitle[existingIndex], explicit {
                    upgradedTitle = title
                    hasExplicitTitle[existingIndex] = true
                } else {
                    upgradedTitle = existing.title
                }

                let mergedCollection = existing.collection ?? cleanedCollection
                let mergedArchived = existing.archived || archived
                var mergedTags = existing.tags
                if !cleanedTags.isEmpty, mergedTags.count < BookmarkExport.maxTagsPerEntry {
                    var seen = Set(mergedTags.map { $0.lowercased() })
                    for tag in cleanedTags where mergedTags.count < BookmarkExport.maxTagsPerEntry {
                        if seen.insert(tag.lowercased()).inserted {
                            mergedTags.append(tag)
                        }
                    }
                }

                existing = SourceEntry(
                    id: existing.id,
                    title: upgradedTitle,
                    url: existing.url,
                    format: existing.format,
                    author: existing.author,
                    html: existing.html,
                    fileURL: existing.fileURL,
                    collection: mergedCollection,
                    tags: mergedTags,
                    archived: mergedArchived,
                    progress: existing.progress,
                    highlights: existing.highlights
                )
                entries[existingIndex] = existing
                return
            }

            guard entries.count < BookmarkExport.maxEntries else { return }
            indexByID[id] = entries.count
            hasExplicitTitle.append(explicit)
            entries.append(
                SourceEntry(
                    id: id,
                    title: title,
                    url: article.url,
                    collection: cleanedCollection,
                    tags: cleanedTags,
                    archived: archived
                )
            )
        }
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    private static func stableID(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for byte in digest {
            out.append(hexDigits[Int(byte >> 4)])
            out.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - CSV

    private struct CSVHeader {
        let url: Int
        let title: Int?
        let folder: Int?
        let tags: Int?
        let archived: Int?
        let status: Int?

        func needs(_ column: Int) -> Bool {
            column == url || column == title || column == folder
                || column == tags || column == archived || column == status
        }
    }

    private static func detectCSVHeader(
        in utf8: String.UTF8View
    ) -> (delimiter: UInt8, header: CSVHeader, bodyStart: String.UTF8View.Index)? {
        for delimiter in [UInt8(ascii: ","), UInt8(ascii: "\t"), UInt8(ascii: ";")] {
            var cursor = skipBlankLines(in: utf8, from: utf8.startIndex)
            guard cursor < utf8.endIndex else { return nil }
            let fields = readCSVHeaderRow(in: utf8, from: &cursor, delimiter: delimiter)
            guard let header = matchCSVHeader(fields, requireCompanion: delimiter != UInt8(ascii: ",")) else {
                continue
            }
            return (delimiter, header, cursor)
        }
        return nil
    }

    private static func matchCSVHeader(_ rawFields: [String], requireCompanion: Bool) -> CSVHeader? {
        var url: Int?
        var title: Int?
        var folder: Int?
        var tags: Int?
        var archived: Int?
        var status: Int?
        var knownCount = 0

        for (index, raw) in rawFields.enumerated() {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch name {
            case "url", "link", "href", "uri", "address":
                if url == nil { url = index; knownCount += 1 }
            case "title", "name":
                if title == nil { title = index; knownCount += 1 }
            case "folder", "collection", "collections", "group", "category":
                if folder == nil { folder = index; knownCount += 1 }
            case "tags", "tag", "labels", "keywords":
                if tags == nil { tags = index; knownCount += 1 }
            case "archived", "is_archived":
                if archived == nil { archived = index; knownCount += 1 }
            case "status", "state":
                if status == nil { status = index; knownCount += 1 }
            case "selection", "timestamp", "created", "note", "excerpt", "id", "time_added", "cover", "highlights":
                knownCount += 1
            default:
                break
            }
        }

        guard let urlIndex = url else { return nil }
        if requireCompanion && knownCount < 2 { return nil }
        return CSVHeader(
            url: urlIndex,
            title: title,
            folder: folder,
            tags: tags,
            archived: archived,
            status: status
        )
    }

    private static func readCSVHeaderRow(
        in utf8: String.UTF8View,
        from index: inout String.UTF8View.Index,
        delimiter: UInt8
    ) -> [String] {
        var fields: [String] = []
        var buffer: [UInt8] = []
        let end = utf8.endIndex

        while true {
            buffer.removeAll(keepingCapacity: true)
            let collect = fields.count < maxCSVColumns
            readCSVField(in: utf8, from: &index, delimiter: delimiter, collect: collect, into: &buffer)
            if collect {
                fields.append(String(decoding: buffer, as: UTF8.self))
            }
            if index < end && utf8[index] == delimiter {
                index = utf8.index(after: index)
                continue
            }
            consumeLineBreak(in: utf8, from: &index)
            break
        }
        return fields
    }

    private static func parseCSV(
        _ utf8: String.UTF8View,
        from start: String.UTF8View.Index,
        delimiter: UInt8,
        header: CSVHeader,
        into store: inout EntryStore
    ) {
        let end = utf8.endIndex
        var index = start
        var buffer: [UInt8] = []
        buffer.reserveCapacity(256)

        while index < end && !store.isFull {
            index = skipBlankLines(in: utf8, from: index)
            guard index < end else { break }

            var rawURL: String?
            var rawTitle: String?
            var rawFolder: String?
            var rawTags: String?
            var rawArchived: String?
            var rawStatus: String?
            var column = 0

            while true {
                let collect = column < maxCSVColumns && header.needs(column)
                if collect { buffer.removeAll(keepingCapacity: true) }
                readCSVField(in: utf8, from: &index, delimiter: delimiter, collect: collect, into: &buffer)

                if collect {
                    let value = String(decoding: buffer, as: UTF8.self)
                    if column == header.url { rawURL = value }
                    else if column == header.title { rawTitle = value }
                    else if column == header.folder { rawFolder = value }
                    else if column == header.tags { rawTags = value }
                    else if column == header.archived { rawArchived = value }
                    else if column == header.status { rawStatus = value }
                }

                if index < end && utf8[index] == delimiter {
                    index = utf8.index(after: index)
                    column += 1
                    continue
                }
                consumeLineBreak(in: utf8, from: &index)
                break
            }

            guard let rawURL else { continue }
            var (collection, archived) = classifyFolderString(rawFolder)
            if isTruthyArchived(rawArchived) || isArchivedStatus(rawStatus) {
                archived = true
            }
            let tags = rawTags.map(parseTagList) ?? []
            store.add(
                rawURL: rawURL,
                rawTitle: rawTitle,
                collection: collection,
                tags: tags,
                archived: archived
            )
        }
    }

    private static func readCSVField(
        in utf8: String.UTF8View,
        from index: inout String.UTF8View.Index,
        delimiter: UInt8,
        collect: Bool,
        into buffer: inout [UInt8]
    ) {
        let end = utf8.endIndex
        guard index < end else { return }

        if utf8[index] == UInt8(ascii: "\"") {
            index = utf8.index(after: index)
            while index < end {
                let byte = utf8[index]
                if byte == UInt8(ascii: "\"") {
                    let next = utf8.index(after: index)
                    if next < end && utf8[next] == UInt8(ascii: "\"") {
                        if collect && buffer.count < maxFieldBytes {
                            buffer.append(UInt8(ascii: "\""))
                        }
                        index = utf8.index(after: next)
                    } else {
                        index = next
                        while index < end {
                            let trailing = utf8[index]
                            if trailing == delimiter || trailing == UInt8(ascii: "\r") || trailing == UInt8(ascii: "\n") {
                                break
                            }
                            index = utf8.index(after: index)
                        }
                        return
                    }
                } else {
                    if collect && buffer.count < maxFieldBytes {
                        buffer.append(byte)
                    }
                    index = utf8.index(after: index)
                }
            }
            return
        }

        while index < end {
            let byte = utf8[index]
            if byte == delimiter || byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "\n") {
                return
            }
            if collect && buffer.count < maxFieldBytes {
                buffer.append(byte)
            }
            index = utf8.index(after: index)
        }
    }

    // MARK: - Netscape / Instapaper / Pocket HTML Bookmarks

    private enum HTMLCapture {
        case none
        case anchor(href: String, tags: String?, buffer: [UInt8])
        case heading(level: Int, buffer: [UInt8])
    }

    private static func parseHTML(
        _ utf8: String.UTF8View,
        from start: String.UTF8View.Index,
        into store: inout EntryStore
    ) {
        let end = utf8.endIndex
        var index = start
        var folderStack: [String?] = []
        var overflowDepth = 0
        var pendingFolder: String?
        var capture: HTMLCapture = .none

        func finishCapture() {
            switch capture {
            case .none:
                return
            case .anchor(let rawHref, let rawTags, let buffer):
                capture = .none
                let href = decodeHTMLEntities(rawHref)
                let rawTitle = decodeHTMLEntities(String(decoding: buffer, as: UTF8.self))
                let tags = rawTags.map { parseTagList(decodeHTMLEntities($0)) } ?? []
                let (collection, archived) = classifyFolderStack(folderStack)
                store.add(
                    rawURL: href,
                    rawTitle: rawTitle,
                    collection: collection,
                    tags: tags,
                    archived: archived
                )
            case .heading(let level, let buffer):
                capture = .none
                let text = decodeHTMLEntities(String(decoding: buffer, as: UTF8.self))
                let clean = normalizeText(text, maxScalars: maxCollectionScalars)
                if level == 1, let clean {
                    let lower = clean.lowercased()
                    if lower == "bookmarks" || lower == "bookmarks menu" {
                        pendingFolder = nil
                    } else {
                        pendingFolder = clean
                    }
                } else {
                    pendingFolder = clean
                }
            }
        }

        while index < end && !store.isFull {
            if utf8[index] != UInt8(ascii: "<") {
                let textStart = index
                while index < end && utf8[index] != UInt8(ascii: "<") {
                    index = utf8.index(after: index)
                }
                appendCapturedBytes(utf8[textStart..<index], to: &capture)
                continue
            }

            let tagOpen = index
            let afterLT = utf8.index(after: index)
            guard afterLT < end else { break }

            let nextByte = utf8[afterLT]
            if nextByte == UInt8(ascii: "!") {
                if startsWith(utf8, at: tagOpen, ascii: "<!--") {
                    index = skipHTMLComment(in: utf8, from: tagOpen)
                } else {
                    index = skipUntilGreaterThan(in: utf8, from: afterLT)
                }
                continue
            }
            if nextByte == UInt8(ascii: "?") {
                index = skipUntilGreaterThan(in: utf8, from: afterLT)
                continue
            }

            var cursor = afterLT
            let isClosing = nextByte == UInt8(ascii: "/")
            if isClosing {
                cursor = utf8.index(after: cursor)
            }

            let nameStart = cursor
            while cursor < end && isASCIITagNameChar(utf8[cursor]) {
                cursor = utf8.index(after: cursor)
            }

            if nameStart == cursor {
                appendCapturedByte(UInt8(ascii: "<"), to: &capture)
                index = afterLT
                continue
            }

            let tagName = lowercasedASCII(utf8[nameStart..<cursor])
            let wantsAnchorAttributes = !isClosing && tagName == "a"
            var hrefAttr: String?
            var tagsAttr: String?
            var isSelfClosing = false

            index = scanTagAttributes(
                in: utf8,
                from: cursor,
                extractAnchor: wantsAnchorAttributes,
                href: &hrefAttr,
                tags: &tagsAttr,
                isSelfClosing: &isSelfClosing
            )

            if !isClosing && (tagName == "script" || tagName == "style") {
                finishCapture()
                index = skipRawHTMLBlock(in: utf8, from: index, closingTag: tagName)
                continue
            }

            switch (isClosing, tagName) {
            case (false, "dl"), (false, "ol"), (false, "ul"):
                finishCapture()
                if folderStack.count < maxNestingDepth {
                    folderStack.append(pendingFolder)
                } else {
                    overflowDepth += 1
                }
                pendingFolder = nil

            case (true, "dl"), (true, "ol"), (true, "ul"):
                finishCapture()
                pendingFolder = nil
                if overflowDepth > 0 {
                    overflowDepth -= 1
                } else if !folderStack.isEmpty {
                    folderStack.removeLast()
                }

            case (false, "h1"):
                finishCapture()
                capture = .heading(level: 1, buffer: [])
            case (false, "h2"):
                finishCapture()
                capture = .heading(level: 2, buffer: [])
            case (false, "h3"):
                finishCapture()
                capture = .heading(level: 3, buffer: [])

            case (true, "h1"), (true, "h2"), (true, "h3"):
                if case .heading = capture { finishCapture() }

            case (false, "a"):
                finishCapture()
                pendingFolder = nil
                if let href = hrefAttr {
                    capture = .anchor(href: href, tags: tagsAttr, buffer: [])
                    if isSelfClosing { finishCapture() }
                }

            case (true, "a"):
                if case .anchor = capture { finishCapture() }

            case (false, "dt"), (false, "li"), (true, "li"):
                finishCapture()

            case (false, "br"):
                appendCapturedByte(UInt8(ascii: " "), to: &capture)

            default:
                break
            }
        }

        finishCapture()
    }

    private static func appendCapturedBytes(_ slice: Substring.UTF8View, to capture: inout HTMLCapture) {
        switch capture {
        case .none:
            return
        case .anchor(let href, let tags, var buffer):
            let remaining = maxFieldBytes - buffer.count
            if remaining > 0 {
                buffer.append(contentsOf: slice.prefix(remaining))
            }
            capture = .anchor(href: href, tags: tags, buffer: buffer)
        case .heading(let level, var buffer):
            let remaining = maxFieldBytes - buffer.count
            if remaining > 0 {
                buffer.append(contentsOf: slice.prefix(remaining))
            }
            capture = .heading(level: level, buffer: buffer)
        }
    }

    private static func appendCapturedByte(_ byte: UInt8, to capture: inout HTMLCapture) {
        switch capture {
        case .none:
            return
        case .anchor(let href, let tags, var buffer):
            if buffer.count < maxFieldBytes { buffer.append(byte) }
            capture = .anchor(href: href, tags: tags, buffer: buffer)
        case .heading(let level, var buffer):
            if buffer.count < maxFieldBytes { buffer.append(byte) }
            capture = .heading(level: level, buffer: buffer)
        }
    }

    private static func scanTagAttributes(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index,
        extractAnchor: Bool,
        href: inout String?,
        tags: inout String?,
        isSelfClosing: inout Bool
    ) -> String.UTF8View.Index {
        let end = utf8.endIndex
        var cursor = start

        while cursor < end {
            cursor = skipASCIIWhitespace(in: utf8, from: cursor)
            guard cursor < end else { return end }

            let b = utf8[cursor]
            if b == UInt8(ascii: ">") {
                return utf8.index(after: cursor)
            }
            if b == UInt8(ascii: "/") {
                let next = utf8.index(after: cursor)
                if next < end && utf8[next] == UInt8(ascii: ">") {
                    isSelfClosing = true
                    return utf8.index(after: next)
                }
                cursor = next
                continue
            }

            let attrNameStart = cursor
            while cursor < end {
                let c = utf8[cursor]
                if isASCIIWhitespace(c) || c == UInt8(ascii: "=") || c == UInt8(ascii: ">") || c == UInt8(ascii: "/") {
                    break
                }
                cursor = utf8.index(after: cursor)
            }
            let attrNameEnd = cursor
            if attrNameStart == attrNameEnd {
                cursor = utf8.index(after: cursor)
                continue
            }

            cursor = skipASCIIWhitespace(in: utf8, from: cursor)
            guard cursor < end, utf8[cursor] == UInt8(ascii: "=") else {
                continue
            }
            cursor = utf8.index(after: cursor)
            cursor = skipASCIIWhitespace(in: utf8, from: cursor)
            guard cursor < end else { return end }

            let valueStart: String.UTF8View.Index
            let valueEnd: String.UTF8View.Index
            let quote = utf8[cursor]
            if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                cursor = utf8.index(after: cursor)
                valueStart = cursor
                while cursor < end && utf8[cursor] != quote {
                    cursor = utf8.index(after: cursor)
                }
                valueEnd = cursor
                if cursor < end {
                    cursor = utf8.index(after: cursor)
                }
            } else {
                valueStart = cursor
                while cursor < end {
                    let c = utf8[cursor]
                    if isASCIIWhitespace(c) || c == UInt8(ascii: ">") {
                        break
                    }
                    cursor = utf8.index(after: cursor)
                }
                valueEnd = cursor
            }

            guard extractAnchor else { continue }
            let nameSlice = utf8[attrNameStart..<attrNameEnd]
            if equalsASCII(nameSlice, lowercased: "href") && href == nil {
                href = boundedUTF8String(utf8[valueStart..<valueEnd], maxBytes: maxFieldBytes)
            } else if (equalsASCII(nameSlice, lowercased: "tags") || equalsASCII(nameSlice, lowercased: "tag")) && tags == nil {
                tags = boundedUTF8String(utf8[valueStart..<valueEnd], maxBytes: maxFieldBytes)
            }
        }
        return end
    }

    private static func skipHTMLComment(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index {
        let end = utf8.endIndex
        var cursor = utf8.index(start, offsetBy: 4, limitedBy: end) ?? end
        while cursor < end {
            if utf8[cursor] == UInt8(ascii: "-"), startsWith(utf8, at: cursor, ascii: "-->") {
                return utf8.index(cursor, offsetBy: 3, limitedBy: end) ?? end
            }
            cursor = utf8.index(after: cursor)
        }
        return end
    }

    private static func skipUntilGreaterThan(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index {
        var cursor = start
        let end = utf8.endIndex
        while cursor < end {
            if utf8[cursor] == UInt8(ascii: ">") {
                return utf8.index(after: cursor)
            }
            cursor = utf8.index(after: cursor)
        }
        return end
    }

    private static func skipRawHTMLBlock(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index,
        closingTag: String
    ) -> String.UTF8View.Index {
        let end = utf8.endIndex
        var cursor = start
        while cursor < end {
            if utf8[cursor] == UInt8(ascii: "<") {
                let afterLT = utf8.index(after: cursor)
                if afterLT < end && utf8[afterLT] == UInt8(ascii: "/") {
                    let nameStart = utf8.index(after: afterLT)
                    var nameEnd = nameStart
                    while nameEnd < end && isASCIITagNameChar(utf8[nameEnd]) {
                        nameEnd = utf8.index(after: nameEnd)
                    }
                    if equalsASCII(utf8[nameStart..<nameEnd], lowercased: closingTag) {
                        return skipUntilGreaterThan(in: utf8, from: nameEnd)
                    }
                }
            }
            cursor = utf8.index(after: cursor)
        }
        return end
    }

    // MARK: - Plain Text URL List

    private static func parsePlainText(_ utf8: String.UTF8View, into store: inout EntryStore) {
        let end = utf8.endIndex
        var index = utf8.startIndex

        while index < end && !store.isFull {
            let lineStart = index
            while index < end && utf8[index] != UInt8(ascii: "\r") && utf8[index] != UInt8(ascii: "\n") {
                index = utf8.index(after: index)
            }
            let lineEnd = index
            consumeLineBreak(in: utf8, from: &index)

            let trimmedStart = skipHorizontalWhitespace(in: utf8, from: lineStart, until: lineEnd)
            guard trimmedStart < lineEnd else { continue }
            if utf8[trimmedStart] == UInt8(ascii: "#") { continue }

            let slice = utf8[trimmedStart..<lineEnd]
            guard slice.count <= maxURLLength else { continue }
            let line = String(decoding: slice, as: UTF8.self)
            store.add(rawURL: line, rawTitle: nil, collection: nil, tags: [], archived: false)
        }
    }

    // MARK: - Normalization, Folders, Tags & Entities

    private static func classifyFolderString(_ raw: String?) -> (collection: String?, archived: Bool) {
        guard let raw else { return (nil, false) }
        let segments = raw
            .components(separatedBy: " / ")
            .compactMap { normalizeText($0, maxScalars: maxCollectionScalars) }
        return classifyNormalizedSegments(segments)
    }

    private static func classifyFolderStack(_ stack: [String?]) -> (collection: String?, archived: Bool) {
        let segments = stack.compactMap { $0 }
        return classifyNormalizedSegments(segments)
    }

    private static func classifyNormalizedSegments(_ segments: [String]) -> (collection: String?, archived: Bool) {
        guard !segments.isEmpty else { return (nil, false) }
        if segments.count == 1 {
            let lower = segments[0].lowercased()
            if lower == "archive" || lower == "archived" || lower == "read archive" {
                return (nil, true)
            }
            if lower == "unread" || lower == "unsorted" {
                return (nil, false)
            }
            return (segments[0], false)
        }
        let joined = segments.joined(separator: " / ")
        return (truncateScalars(joined, max: maxCollectionScalars), false)
    }

    private static func isTruthyArchived(_ raw: String?) -> Bool {
        guard let raw else { return false }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "y", "archive", "archived":
            return true
        default:
            return false
        }
    }

    private static func isArchivedStatus(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value == "archive" || value == "archived"
    }

    private struct NamedTag: Decodable {
        let name: String
    }

    private static func parseTagList(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.first == "[", trimmed.last == "]",
           let data = trimmed.data(using: .utf8) {
            if let decoded = try? JSONDecoder().decode([String].self, from: data) {
                return normalizeTags(decoded)
            }
            if let named = try? JSONDecoder().decode([NamedTag].self, from: data) {
                return normalizeTags(named.map(\.name))
            }
        }
        let pieces = trimmed.split(whereSeparator: { $0 == "," || $0 == "|" }).map(String.init)
        return normalizeTags(pieces)
    }

    private static func normalizeTags(_ rawTags: [String]) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for raw in rawTags {
            guard result.count < maxTagsPerEntry else { break }
            guard let clean = normalizeText(raw, maxScalars: maxTagScalars) else { continue }
            if seen.insert(clean.lowercased()).inserted {
                result.append(clean)
            }
        }
        return result
    }

    private static func normalizeText(_ raw: String, maxScalars: Int) -> String? {
        var out = String.UnicodeScalarView()
        var pendingSpace = false

        for scalar in raw.unicodeScalars {
            if scalar.properties.isWhitespace || scalar == "\u{00A0}" {
                if !out.isEmpty { pendingSpace = true }
                continue
            }
            if scalar.value < 0x20 || scalar.value == 0x7F {
                continue
            }
            if pendingSpace {
                guard out.count < maxScalars else { break }
                out.append(" ")
                pendingSpace = false
            }
            guard out.count < maxScalars else { break }
            out.append(scalar)
        }

        return out.isEmpty ? nil : String(out)
    }

    private static func truncateScalars(_ text: String, max: Int) -> String {
        guard text.unicodeScalars.count > max else { return text }
        return String(text.unicodeScalars.prefix(max))
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        let utf8 = text.utf8
        guard utf8.contains(UInt8(ascii: "&")) else { return text }

        var out: [UInt8] = []
        out.reserveCapacity(utf8.count)
        let end = utf8.endIndex
        var index = utf8.startIndex

        while index < end {
            let byte = utf8[index]
            if byte != UInt8(ascii: "&") {
                out.append(byte)
                index = utf8.index(after: index)
                continue
            }

            let entityStart = utf8.index(after: index)
            var scan = entityStart
            var steps = 0
            var semicolon: String.UTF8View.Index?
            while scan < end && steps < 12 {
                let c = utf8[scan]
                if c == UInt8(ascii: ";") {
                    semicolon = scan
                    break
                }
                if c == UInt8(ascii: "&") || isASCIIWhitespace(c) {
                    break
                }
                scan = utf8.index(after: scan)
                steps += 1
            }

            if let semicolon,
               let scalar = resolveHTMLEntity(utf8[entityStart..<semicolon]) {
                out.append(contentsOf: String(scalar).utf8)
                index = utf8.index(after: semicolon)
            } else {
                out.append(byte)
                index = entityStart
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func resolveHTMLEntity(_ slice: Substring.UTF8View) -> Unicode.Scalar? {
        guard !slice.isEmpty else { return nil }
        let first = slice[slice.startIndex]
        if first == UInt8(ascii: "#") {
            let restStart = slice.index(after: slice.startIndex)
            guard restStart < slice.endIndex else { return nil }
            let second = slice[restStart]
            let codePoint: UInt32?
            if second == UInt8(ascii: "x") || second == UInt8(ascii: "X") {
                let digits = String(decoding: slice[slice.index(after: restStart)..<slice.endIndex], as: UTF8.self)
                codePoint = UInt32(digits, radix: 16)
            } else {
                let digits = String(decoding: slice[restStart..<slice.endIndex], as: UTF8.self)
                codePoint = UInt32(digits, radix: 10)
            }
            guard let codePoint, codePoint != 0, let scalar = Unicode.Scalar(codePoint) else { return nil }
            return scalar
        }

        switch String(decoding: slice, as: UTF8.self) {
        case "amp", "AMP": return "&"
        case "lt", "LT": return "<"
        case "gt", "GT": return ">"
        case "quot", "QUOT": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        case "mdash": return "\u{2014}"
        case "ndash": return "\u{2013}"
        case "lsquo": return "\u{2018}"
        case "rsquo": return "\u{2019}"
        case "ldquo": return "\u{201C}"
        case "rdquo": return "\u{201D}"
        case "hellip": return "\u{2026}"
        case "copy": return "\u{00A9}"
        case "reg": return "\u{00AE}"
        case "trade": return "\u{2122}"
        case "middot": return "\u{00B7}"
        case "bull": return "\u{2022}"
        case "laquo": return "\u{00AB}"
        case "raquo": return "\u{00BB}"
        case "times": return "\u{00D7}"
        default: return nil
        }
    }

    // MARK: - Byte Helpers

    private static func stripUTF8BOM(_ data: Data) -> Data {
        if data.count >= 3 {
            let i0 = data.startIndex
            let i1 = data.index(after: i0)
            let i2 = data.index(after: i1)
            if data[i0] == 0xEF && data[i1] == 0xBB && data[i2] == 0xBF {
                return data[data.index(after: i2)...]
            }
        }
        return data
    }

    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
            || byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "\n")
    }

    private static func isASCIITagNameChar(_ byte: UInt8) -> Bool {
        (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
            || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
            || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
    }

    private static func skipASCIIWhitespace(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index {
        var cursor = start
        while cursor < utf8.endIndex && isASCIIWhitespace(utf8[cursor]) {
            cursor = utf8.index(after: cursor)
        }
        return cursor
    }

    private static func skipHorizontalWhitespace(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index,
        until limit: String.UTF8View.Index
    ) -> String.UTF8View.Index {
        var cursor = start
        while cursor < limit && (utf8[cursor] == UInt8(ascii: " ") || utf8[cursor] == UInt8(ascii: "\t")) {
            cursor = utf8.index(after: cursor)
        }
        return cursor
    }

    private static func skipBlankLines(
        in utf8: String.UTF8View,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index {
        var cursor = start
        while cursor < utf8.endIndex && (utf8[cursor] == UInt8(ascii: "\r") || utf8[cursor] == UInt8(ascii: "\n")) {
            cursor = utf8.index(after: cursor)
        }
        return cursor
    }

    private static func consumeLineBreak(in utf8: String.UTF8View, from index: inout String.UTF8View.Index) {
        let end = utf8.endIndex
        guard index < end else { return }
        if utf8[index] == UInt8(ascii: "\r") {
            index = utf8.index(after: index)
            if index < end && utf8[index] == UInt8(ascii: "\n") {
                index = utf8.index(after: index)
            }
        } else if utf8[index] == UInt8(ascii: "\n") {
            index = utf8.index(after: index)
        }
    }

    private static func startsWith(
        _ utf8: String.UTF8View,
        at start: String.UTF8View.Index,
        ascii prefix: String
    ) -> Bool {
        var cursor = start
        for expected in prefix.utf8 {
            guard cursor < utf8.endIndex, utf8[cursor] == expected else { return false }
            cursor = utf8.index(after: cursor)
        }
        return true
    }

    private static func lowercasedASCII(_ slice: Substring.UTF8View) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(slice.count)
        for byte in slice {
            if byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") {
                out.append(byte + 32)
            } else {
                out.append(byte)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func equalsASCII(_ slice: Substring.UTF8View, lowercased expected: String) -> Bool {
        guard slice.count == expected.utf8.count else { return false }
        var a = slice.startIndex
        for b in expected.utf8 {
            var c = slice[a]
            if c >= UInt8(ascii: "A") && c <= UInt8(ascii: "Z") { c += 32 }
            if c != b { return false }
            a = slice.index(after: a)
        }
        return true
    }

    private static func boundedUTF8String(_ slice: Substring.UTF8View, maxBytes: Int) -> String {
        if slice.count <= maxBytes {
            return String(decoding: slice, as: UTF8.self)
        }
        return String(decoding: slice.prefix(maxBytes), as: UTF8.self)
    }
}
