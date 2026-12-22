import SwiftUI

/// A second sandbox to drive the system share sheet without using the
/// simulator owner's browser, browsing history or clipboard.
@main struct ShareSource: App {
    var body: some Scene {
        WindowGroup {
            if let link = ProcessInfo.processInfo.environment["INKLING_SHARE_URL"], let url = URL(string: link) {
                VStack(spacing: 32) {
                    ShareLink(item: url) { Text("Share article") }
                        .accessibilityIdentifier("send-article")
                    ShareLink(item: "Notes from the tidal pools\n\(link)#crabs") { Text("Share as text") }
                        .accessibilityIdentifier("send-text")
                }
            }
        }
    }
}
