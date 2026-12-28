import Foundation
import Network
import Synchronization

/// A real URLSession fetch with a controlled outage, confined to loopback.
nonisolated final class SharedPageServer: Sendable {
    private let listener: NWListener
    private let online = Mutex(false)
    private let artwork = Mutex(false)
    private let queue = DispatchQueue(label: "inkling.shared-page")

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] request, _, _, _ in
                let available = self?.online.withLock { $0 } ?? false
                let status = available ? "200 OK" : "503 Service Unavailable"
                let path = request.flatMap { String(data: $0, encoding: .utf8)?.split(separator: " ").dropFirst().first }
                if let path, ["/logo.png", "/photo.jpg"].contains(path) {
                    let icon = path == "/logo.png"
                    let name = icon ? "wikisource-icon.png" : "haywain.jpg"
                    let demo = ProcessInfo.processInfo.environment["INKLING_DEMO"]
                    let enabled = available && self?.artwork.withLock { $0 } == true
                    let data = enabled ? demo.flatMap { try? Data(contentsOf: URL(filePath: $0).appending(path: "pictures/\(name)")) } : nil
                    let result = data == nil ? "404 Not Found" : "200 OK"
                    let type = icon ? "image/png" : "image/jpeg"
                    let header = "HTTP/1.1 \(result)\r\nContent-Type: \(type)\r\nContent-Length: \(data?.count ?? 0)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(header.utf8) + (data ?? Data()), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
                let body: String
                switch path {
                case "/guide":
                    body = """
                    <html><head><title>Reading the shore</title>
                    <meta property="og:image" content="/photo.jpg"><link rel="icon" href="/logo.png">
                    <meta property="og:site_name" content="Coastal Journal"></head>
                    <body><article class="instapaper_body"><h1>Reading the shore</h1>
                    <p>Look for the <a href="/pools">tidal pools</a> as the water retreats.
                    The rocks hold the day’s warmth<span class="marginnote">The pools can be several degrees warmer than the sea.
                    See <a href="/pools">Notes from the tidal pools</a> for a closer look.</span> long after the sun has gone.</p>
                    <p>A line of shells marks the <a href="/w/tide">highest tide</a>.<sup data-footnote-reference><a href="#fn2">2</a></sup>
                    Use the line as a guide and pause to watch the small changes around your feet.</p>
                    <p>When the sea begins to rise, the first waves fill the channels.
                    Stand quietly at the edge and notice how quickly the smallest pools join up.</p>
                    <ol class="footnotes"><li id="fn2" role="doc-endnote"><p>Spring tides occur twice a month.
                    <a role="doc-backlink" href="#ref">↩</a></p></li></ol>
                    </article></body></html>
                    """
                case "/w/tide":
                    body = """
                    <html><head><title>Tide — Coastal Journal</title></head><body>
                    <h1 class="LWTagPage-title">Tide</h1>
                    <div class="LWTagPage-wikiSection"><div class="ContentStyles-tagBody">
                    <p>A <strong>tide</strong> is a rise or fall in sea level caused mainly by the gravitational pull of the Moon and the Sun.</p>
                    <p>See <a href="/pools">Notes from the tidal pools</a> for an example.</p>
                    </div></div><aside>Related discussions</aside></body></html>
                    """
                case "/members":
                    // A signed-in reader's page: the site puts the rest there after it opens. A download is cut short.
                    body = """
                    <html><head><title>The tide book</title></head>
                    <body><article><h1>The tide book</h1>
                    <p>The tide comes in twice a day, and every fisherman along this shore keeps his own book of it.
                    Mine begins in the winter my father sold the second boat.</p>
                    <p id="rest">Sign in to read on.</p></article>
                    <form><input type="hidden" name="session" value="private-session-value"></form>
                    <script>document.getElementById("rest").textContent = "The harbour was still then, and nobody had thought to measure it " +
                    "until the engineers arrived with their poles, their patience and a brass instrument no one could name.";</script></body></html>
                    """
                default:
                    body = """
                    <html><head><title>Notes from the tidal pools</title></head>
                    <body><article><h1>Notes from the tidal pools</h1>
                    <p>After the summer storms, the small pools between the rocks fill with clear water.
                    For an hour before the tide comes in, a visitor can see the bright shells of tiny crabs.</p>
                    <p>It takes some patience to see the first movement. The water settles, a shell shifts,
                    and another crab edges out from under a ribbon of kelp. We return each morning to watch.</p>
                    </article></body></html>
                    """
                }
                let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
    }

    var port: UInt16? { listener.port.flatMap { $0.rawValue > 0 ? $0.rawValue : nil } }
    func showArtwork(_ enabled: Bool) { artwork.withLock { $0 = enabled } }
    func disconnect() { online.withLock { $0 = false } }
    func restore() { online.withLock { $0 = true } }
    func stop() { listener.cancel() }
}
