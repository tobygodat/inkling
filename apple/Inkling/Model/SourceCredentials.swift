#if os(iOS)
import Foundation
import InklingCore
import Security

/// Source credentials never enter the sync folder, defaults or the App Group.
final class SourceCredentials {
    private let service = (Bundle.main.bundleIdentifier ?? "Inkling") + ".sources"
    private let isolated = ProcessInfo.processInfo.environment["INKLING_DATA_DIR"] != nil
    private var memory: [String: String] = [:]

    private func attributes(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id]
    }

    func token(_ id: String) throws -> String {
        if isolated { return memory[id] ?? "" }
        var query = attributes(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &result)
        guard code == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw SourceFailure("Reconnect this source to continue importing.")
        }
        return value
    }

    func save(_ token: String, id: String) throws {
        guard !token.isEmpty else { throw SourceFailure("Enter an access token.") }
        if isolated { memory[id] = token; return }
        let query = attributes(id)
        let value: [String: Any] = [kSecValueData as String: Data(token.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let update = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        let result = update == errSecItemNotFound ? SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil) : update
        if result != errSecSuccess { throw SourceFailure("Couldn’t keep the access token in Keychain.") }
    }

    func remove(_ id: String) throws {
        if isolated { memory[id] = nil; return }
        let result = SecItemDelete(attributes(id) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw SourceFailure("Couldn’t disconnect. Try again when the iPhone is unlocked.")
        }
    }
}

nonisolated final class ImportPictures: Fetcher {
    private let fetcher: PictureFetcher

    init(session: URLSession) { fetcher = PictureFetcher(session: session, timeout: 6) }

    func fetch(url: String) -> Data? {
        guard !Task.isCancelled, let image = URL(string: url), SourceAddress.allowed(image) else { return nil }
        return fetcher.fetch(url: url)
    }
}

#if targetEnvironment(simulator)
/// An isolated provider for native journeys. A missing fixture must fail
/// locally rather than falling through to a real account.
nonisolated final class SourceFixtures: Fetcher {
    private let files: URL

    init?(folder: URL) {
        files = folder.appending(path: "SourceFixtures", directoryHint: .isDirectory)
        guard Bundle.main.bundleIdentifier == "com.tobygodat.inkling.native.snaps",
              ProcessInfo.processInfo.environment["INKLING_FAKE_AI"] == "1",
              ProcessInfo.processInfo.environment["INKLING_DATA_DIR"] != nil,
              FileManager.default.fileExists(atPath: files.path) else { return nil }
    }

    func fetch(url: String) -> Data? { nil }

    func respond(_ request: URLRequest) throws -> Data {
        guard let url = request.url else { throw URLError(.badURL) }
        let file: String
        switch url.host {
        case "readwise.io":
            if url.path.contains("/export") { file = "marks.json" }
            else if url.query?.contains("id=") == true { file = "repair.json" }
            else if url.query?.contains("pageCursor=") == true { file = "page2.json" }
            else if url.query?.contains("updatedAfter=") == true { file = "updates.json" }
            else { file = "reader.json" }
        case "api.notion.com": file = url.path.contains("/databases/") ? "database.json" : "notion.json"
        case "api.raindrop.io": file = url.path.contains("/collections") ? "collections.json" : "bookmarks.json"
        case "www.lesswrong.com": file = "posts.xml"
        case "coast.example":
            guard request.value(forHTTPHeaderField: "Authorization") == nil else { throw URLError(.noPermissionsToReadFile) }
            switch url.pathExtension {
            case "epub": file = "walden.epub"
            case "pdf": file = "rfc2616.pdf"
            default: file = "article.html"
            }
        default: throw URLError(.unsupportedURL)
        }
        guard let data = try? Data(contentsOf: files.appending(path: file)) else { throw URLError(.notConnectedToInternet) }
        return data
    }
}
#endif
#endif
