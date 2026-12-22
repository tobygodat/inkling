#if os(iOS)
import InklingCore
import SwiftUI

struct SharedLinkStatus: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var inspecting: SharedInbox.Failure?
    @State private var removing: SharedInbox.Failure?
    private var inbox: SharedInbox { shelf.sharedInbox }

    var body: some View {
        if let url = inbox.importing {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Downloading from \(url.host() ?? "shared link")…").lineLimit(2)
                Spacer()
            }
            .foregroundStyle(Color(palette.muted))
            .font(.inter(14, relativeTo: .subheadline))
            .frame(minHeight: 44)
            .accessibilityIdentifier("share-importing")
        } else if let failure = inbox.failures.first {
            VStack(alignment: .leading, spacing: 6) {
                Text(inbox.failures.count == 1 ? "Article still queued" : "\(inbox.failures.count) articles still queued")
                    .font(.serif(19, weight: .semibold, relativeTo: .headline))
                Text("\(failure.id.host() ?? "Shared link") · \(failure.reason)")
                    .font(.inter(14, relativeTo: .subheadline))
                    .foregroundStyle(Color(palette.muted))
                    .fixedSize(horizontal: false, vertical: true)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 18))
                layout {
                    Button { Task { await inbox.receive(in: shelf) } } label: {
                        Text(inbox.failures.count == 1 ? "Retry" : "Retry all")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityIdentifier("share-retry")
                    Button { inspecting = failure } label: {
                        HStack(spacing: 6) {
                            Text("Details")
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .accessibilityHint("See the reason or copy the link")
                    .accessibilityIdentifier("share-failure")
                    Button { removing = failure } label: {
                        Text("Remove").frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityIdentifier("share-remove")
                    .alert("Remove this link from the queue?", isPresented: Binding(
                        get: { removing != nil }, set: { if !$0 { removing = nil } }
                    ), presenting: removing) { info in
                        Button("Remove from queue") { Task { await inbox.discard(info.article, in: shelf) } }
                        Button("Cancel", role: .cancel) {}
                    } message: { info in Text(info.id.absoluteString) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .background(Color(palette.segment), in: .rect(cornerRadius: 16))
            .buttonStyle(InklingPressStyle())
            .font(.inter(14, weight: .medium, relativeTo: .subheadline))
            .foregroundStyle(Color(palette.ink))
            .alert("Shared link", isPresented: Binding(get: { inspecting != nil }, set: { if !$0 { inspecting = nil } }),
                   presenting: inspecting) { info in
                Button("Copy link") { UIPasteboard.general.url = info.id }
                Button("Keep for later", role: .cancel) {}
            } message: { info in
                Text("\(info.id.absoluteString)\n\n\(info.reason)")
            }
        }
    }
}
#endif
