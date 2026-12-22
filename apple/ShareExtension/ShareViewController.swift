import SwiftUI
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        Fonts.register()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let content = ShareArticle(items: items) { [weak self] saved in
            if saved {
                self?.extensionContext?.completeRequest(returningItems: nil)
            } else {
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            }
        }
        let host = UIHostingController(rootView: content)
        addChild(host)
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct ShareArticle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var article: SharedArticle?
    @State private var problem: String?
    @State private var saved = false
    let items: [NSExtensionItem]
    let finish: (Bool) -> Void
    private let action = SharedArticleQueue.savesToLibrary ? "Save to Library" : "Save to Inbox"

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture { if !saved { finish(false) } }
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                card.fixedSize(horizontal: false, vertical: true)
                ScrollView { card }
            }
            .frame(maxWidth: 480)
            .background(.background, in: .rect(cornerRadius: Corner.sheet))
            .padding(Space.row)
            .padding(.bottom, Space.near)
        }
        .task {
            article = await incomingLink()
            if article == nil { problem = "Share a single article link from your browser or another app." }
        }
        .sensoryFeedback(.success, trigger: saved)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Space.inset) {
            HStack(spacing: Space.near) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.title3.weight(.medium))
                    .accessibilityHidden(true)
                Text("Inkling")
                    .font(.serif(.page))
                Spacer(minLength: 0)
                Button { finish(false) } label: {
                    Image(systemName: "xmark")
                        .font(.inter(.small, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(.quaternary, in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("Cancel")
                .accessibilityIdentifier("share-cancel")
                .disabled(saved)
                .opacity(saved ? 0 : 1)
                .animation(InklingMotion.touch, value: saved)
            }
            if let problem {
                Text(problem).font(.inter(.reading))
            } else if let article {
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(article.url.host() ?? article.url.absoluteString)
                        .font(.inter(.reading, weight: .semibold))
                        .lineLimit(2)
                    Text(article.url.absoluteString)
                        .font(.inter(.body))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
                Text("Open Inkling to download the article for offline reading.")
                    .font(.inter(.body))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button { save(article) } label: {
                    ZStack {
                        Text(action).opacity(saved ? 0 : 1)
                        Label("Link queued", systemImage: "checkmark")
                            .opacity(saved ? 1 : 0)
                            .scaleEffect(saved || reduceMotion ? 1 : 0.94)
                    }
                    .font(.inter(.reading, weight: .semibold))
                    .padding(.vertical, Space.row)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.background)
                    .background(.primary, in: .capsule)
                    .contentShape(.capsule)
                    .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.place, value: saved)
                }
                .buttonStyle(.plain)
                .disabled(saved)
                .accessibilityLabel(saved ? "Link queued" : action)
                .accessibilityHint("The article downloads when you open Inkling.")
                .accessibilityIdentifier("share-save")
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.row)
        .padding(.bottom, Space.page)
    }

    private func save(_ article: SharedArticle) {
        guard !saved else { return }
        guard let queue = SharedArticleQueue.shared() else {
            problem = "Inkling can’t access shared links. Open Inkling and paste the link with Save a Link."
            return
        }
        do {
            try queue.enqueue(article)
            saved = true
            UIAccessibility.post(notification: .announcement, argument: "Link queued. Open Inkling to download the article.")
            Task {
                try? await Task.sleep(for: .milliseconds(1000))
                finish(true)
            }
        } catch {
            problem = "The link couldn’t be saved on this iPhone. Check your available storage and try again."
        }
    }

    private func incomingLink() async -> SharedArticle? {
        let providers = items.flatMap { $0.attachments ?? [] }
        // Browsers often offer a title, preview image and URL. Prefer the URL
        // they supply explicitly over inferring an address from their text.
        for type in [UTType.url, .plainText] {
            let matches = providers.filter { $0.hasItemConformingToTypeIdentifier(type.identifier) }
            guard matches.count <= 1 else { return nil }
            if let provider = matches.first, let link = await article(from: provider, type: type) { return link }
        }
        guard items.count == 1, let text = items.first?.attributedContentText?.string else { return nil }
        return SharedArticle.fromText(text)
    }

    private func article(from provider: NSItemProvider, type: UTType) async -> SharedArticle? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: SharedArticle(url.absoluteString))
                } else if let text = item as? String {
                    continuation.resume(returning: SharedArticle.fromText(text))
                } else if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: SharedArticle.fromText(text))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
