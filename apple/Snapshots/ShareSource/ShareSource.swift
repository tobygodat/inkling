import SwiftUI
import UIKit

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
                    ShareLink(item: "“The water settles, a shell shifts, and another crab edges out.”") { Text("Share a quote") }
                        .accessibilityIdentifier("send-quote")
                    ShareLink(items: [url, url.deletingLastPathComponent().appending(path: "guide")]) { Text("Share two") }
                        .accessibilityIdentifier("send-several")
                    let guide = url.deletingLastPathComponent().appending(path: "guide")
                    // Two reminders and a link, as an app hands over plain values.
                    Button("Share reminders") { share(["Ask Jo about \(link)", "Call Mi", guide]) }
                        .accessibilityIdentifier("send-reminders")
                    // Whole items: one names its link, the other has two notes above one.
                    Button("Share items") {
                        share([Whole(as: guide, item(title: "Reading the shore", said: "Reading the shore", [NSItemProvider(object: guide as NSURL)])),
                               Whole(as: "Call Mi", item([NSItemProvider(object: "Call Mi\r\nBring notes\r\n\(link)" as NSString)]))])
                    }
                        .accessibilityIdentifier("send-items")
                    Button("Share titled") { share([Whole(as: guide, item(title: "Reading the shore", said: "Reading the shore", [NSItemProvider(object: guide as NSURL)]))]) }
                        .accessibilityIdentifier("send-titled")
                    // What Safari's page script leaves, with a reminder beside it.
                    Button("Share page") {
                        let page = ["url": link, "title": "Notes from the tidal pools", "words": "", "html": Self.page]
                        let read = NSItemProvider(item: [NSExtensionJavaScriptPreprocessingResultsKey: page] as NSDictionary, typeIdentifier: "com.apple.property-list")
                        share([Whole(as: url, item(title: "Notes from the tidal pools", [read])), "Call Mi"])
                    }
                        .accessibilityIdentifier("send-page")
                }
            }
        }
    }

    private static let page = """
    <html><head><title>Notes from the tidal pools</title></head><body><article><h1>Notes from the tidal pools</h1>
    <p>After the summer storms, the small pools between the rocks fill with clear water. For an hour before the tide comes in, a visitor can see the bright shells of tiny crabs.</p>
    <p>Only this copy says that the keeper counted ninety-one lanterns along the wall, and wrote each one down before the lamps went out for the night.</p>
    </article></body></html>
    """

    private func item(title: String? = nil, said: String? = nil, _ attachments: [NSItemProvider]) -> NSExtensionItem {
        let item = NSExtensionItem()
        item.attributedTitle = title.map { NSAttributedString(string: $0) }
        item.attributedContentText = said.map { NSAttributedString(string: $0) }
        item.attachments = attachments
        return item
    }

    private func share(_ items: [Any]) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        scene?.keyWindow?.rootViewController?.present(UIActivityViewController(activityItems: items, applicationActivities: nil), animated: true)
    }
}

/// Hands over a whole extension item. The system picks the apps to offer by `sample`, since it offers none for the item.
private final class Whole: NSObject, UIActivityItemSource {
    let sample: Any, item: NSExtensionItem
    init(as sample: Any, _ item: NSExtensionItem) { (self.sample, self.item) = (sample, item) }
    func activityViewControllerPlaceholderItem(_: UIActivityViewController) -> Any { sample }
    func activityViewController(_: UIActivityViewController, itemForActivityType _: UIActivity.ActivityType?) -> Any? { item }
}
