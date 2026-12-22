import Darwin
import Foundation

public nonisolated struct SourceFailure: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public nonisolated enum SourceAddress {
    /// The import key keeps parameters that could select a different article.
    public static func cleaned(_ address: String) -> URL? {
        guard let url = SharedArticle(address)?.url, allowed(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        if let query = parts.percentEncodedQuery {
            let kept = query.split(separator: "&").filter { pair in
                let name = pair.prefix(while: { $0 != "=" }).lowercased()
                return !name.hasPrefix("utm_") && !["fbclid", "gclid", "mc_eid", "mc_cid"].contains(name)
            }
            parts.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        }
        return parts.url
    }

    /// Imports may follow many links without a tap. Accept public web addresses only.
    public static func allowed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              url.user == nil, url.password == nil, ["http", "https"].contains(url.scheme?.lowercased()),
              host.contains("."), !host.contains(":"), !host.contains("%"), !host.hasSuffix(".local"),
              !host.hasSuffix(".localhost"), !host.hasSuffix(".internal"), !host.hasSuffix(".home.arpa"),
              url.port == nil || url.port == 443 || url.port == 80 else { return false }
        var address = in_addr()
        if inet_aton(host, &address) == 1 {
            let ip = UInt32(bigEndian: address.s_addr)
            let first = ip >> 24, second = (ip >> 16) & 255
            return first > 0 && first < 224 && first != 10 && first != 127
                && !(first == 172 && (16...31).contains(second))
                && !(first == 169 && second == 254) && !(first == 192 && second == 168)
                && !(first == 100 && (64...127).contains(second))
        }
        return host.split(separator: ".").last?.contains(where: \.isLetter) == true
    }
}
