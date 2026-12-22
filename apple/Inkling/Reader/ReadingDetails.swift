#if os(iOS)
import InklingCore
import SwiftUI

/// A tab can stay mounted while another tab, another reader, or a sheet covers
/// it. Only the front page owns the clock, even during interactive navigation.
struct ReadingTracker: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    let model: ReaderModel
    let slot: TabSlot
    let covered: Bool

    var body: some View {
        let asker = shelf.asker
        let active = shelf.foreground && model.ready && !covered && !asker.composing && !asker.adding
            && !asker.choosingProvider && !navigator.savingLink && !navigator.addingBook
            && navigator.isActiveSlot(slot) && navigator.isTopReader(model.item.id, in: slot)
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: active ? ObjectIdentifier(model) : nil, initial: true) { _, owner in
                if owner != nil { shelf.startReading(model) } else { shelf.stopReading(model) }
            }
            .onChange(of: model.touches) { if active { shelf.checkpoint(interacted: true) } }
            .onDisappear { shelf.stopReading(model) }
            .task(id: active) {
                guard active else { return }
                shelf.startReading(model)
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    shelf.checkpoint()
                }
            }
    }
}

struct Place: View {
    @AppStorage("inkling.compactReader") private var compactReader = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: Item
    let model: ReaderModel?
    let palette: Palette
    let show: () -> Void

    var body: some View {
        let text = model?.placeText ?? ReaderModel.placeLabel(item: item, progress: Double(item.progress))
        Button(action: show) {
            HStack(spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    Text(text).fixedSize()
                    if let percent = text.components(separatedBy: " · ").last, percent != text {
                        Text(percent)
                    } else {
                        Text(text.replacingOccurrences(of: " left", with: ""))
                    }
                }
                .font(.inter(13, weight: .medium, relativeTo: .footnote))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.quick, value: text)
                if compactReader && model?.highlights.isEmpty == false {
                    Image(systemName: "highlighter")
                        .font(.system(size: 13, weight: .medium))
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(palette.muted))
            }
            .foregroundStyle(Color(palette.ink))
            .frame(minWidth: 44, maxWidth: (model?.chapters ?? Int(item.chapters)) > 1 ? 84 : 130, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .disabled(model == nil)
        .accessibilityLabel(text)
        .accessibilityHint("Shows reading progress and highlights")
        .accessibilityIdentifier("place")
    }
}

struct ReadingDetails: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let model: ReaderModel
    let source: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Text(model.item.title)
                        .font(.serif(24, weight: .semibold, relativeTo: .title2))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 5)
                    if let source, let url = SharedArticle(source)?.url {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Share article link")
                        .accessibilityIdentifier("share-article")
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .background(Color(palette.segment), in: .circle)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("close-reading-details")
                }
                if model.chapters > 1 {
                    Text(model.rendered.titles[model.chapter])
                        .font(.serif(17, relativeTo: .body))
                        .foregroundStyle(Color(palette.muted))
                }
                ProgressView(value: model.progress)
                    .tint(Color(palette.progress))
                    .padding(.top, 18)
                    .accessibilityHidden(true)
                ViewThatFits {
                    HStack {
                        progress.fixedSize()
                        Spacer(minLength: 8)
                        readTime.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) { progress; readTime }
                }
                .font(.inter(13, weight: .medium, relativeTo: .footnote))
                .monospacedDigit()
                .padding(.top, 9)

                if let item = shelf.item(model.item.id) {
                    let archived = shelf.isArchived(item.id)
                    let isLibrary = shelf.isLibraryItem(item)
                    if item.kind == .article && !isLibrary {
                        let archive = Button {
                            shelf.setArchived(item, !archived)
                        } label: {
                            Label(archived ? "Bring back to Inbox" : "Archive article",
                                  systemImage: archived ? "arrow.uturn.backward" : "archivebox")
                                .font(.inter(15, weight: .medium, relativeTo: .body))
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityIdentifier("archive-from-reader")
                        ViewThatFits(in: .horizontal) {
                            if let source, let url = SharedArticle(source)?.url {
                                let original = Link(destination: url) {
                                    Label("Open original", systemImage: "arrow.up.right")
                                        .font(.inter(15, weight: .medium, relativeTo: .body))
                                        .frame(minHeight: 44)
                                        .contentShape(.rect)
                                }
                                .accessibilityIdentifier("open-original")
                                HStack(spacing: 12) {
                                    archive.fixedSize()
                                    Spacer(minLength: 0)
                                    original.fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 0) { archive; original }
                            } else {
                                archive
                            }
                        }
                        .padding(.top, 6)
                    } else {
                        let finished = model.isFinished
                        let completion = Button {
                            model.setFinished(!finished)
                        } label: {
                            Label(
                                finished ? "Mark as Unread" : "Mark as Finished",
                                systemImage: finished ? "book.closed" : "checkmark.circle"
                            )
                            .font(.inter(15, weight: .medium, relativeTo: .body))
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .accessibilityIdentifier("toggle-finished-from-reader")
                        let archive = Button {
                            shelf.setArchived(item, !archived)
                        } label: {
                            Label(
                                archived ? (shelf.sources.routesToLibrary(item) ? "Bring back to Library" : "Bring back to Inbox") :
                                    (item.kind == .article ? "Archive article" : "Archive book"),
                                systemImage: archived ? "arrow.uturn.backward" : "archivebox"
                            )
                            .font(.inter(15, weight: .medium, relativeTo: .body))
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .accessibilityIdentifier("archive-from-reader")
                        VStack(alignment: .leading, spacing: 0) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 12) {
                                    completion.fixedSize()
                                    Spacer(minLength: 0)
                                    archive.fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 0) {
                                    completion
                                    archive
                                }
                            }
                            if item.kind == .article, let source, let url = SharedArticle(source)?.url {
                                Link(destination: url) {
                                    Label("Open original", systemImage: "arrow.up.right")
                                        .font(.inter(15, weight: .medium, relativeTo: .body))
                                        .frame(minHeight: 44)
                                        .contentShape(.rect)
                                }
                                .accessibilityIdentifier("open-original")
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                let imports = shelf.importedNotebooks(for: model.item)
                Text(model.highlights.isEmpty && !imports.isEmpty ? "Imported highlights" : "Highlights")
                    .font(.serif(20, weight: .semibold, relativeTo: .title3))
                    .padding(.top, 14)
                    .padding(.bottom, 6)
                if model.highlights.isEmpty && imports.isEmpty {
                    Text("Select text on the page and tap Highlight.")
                        .font(.inter(14, relativeTo: .subheadline))
                        .foregroundStyle(Color(palette.muted))
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(model.highlights, id: \.self) { passage in
                            Divider().overlay(Color(palette.hairline))
                            Button {
                                dismiss()
                                model.go(to: passage)
                            } label: {
                                HStack(spacing: 16) {
                                    Text(passage.words)
                                        .font(.serif(17, relativeTo: .body))
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(4)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "arrow.up.right")
                                        .font(.footnote.weight(.medium))
                                        .foregroundStyle(Color(palette.muted))
                                }
                                .padding(.vertical, 12)
                                .frame(minHeight: 48)
                                .contentShape(.rect)
                            }
                            .accessibilityIdentifier("passage")
                        }
                    }
                }
                if !imports.isEmpty && !model.highlights.isEmpty {
                    Text("Imported highlights")
                        .font(.serif(20, weight: .semibold, relativeTo: .title3))
                        .padding(.top, 12)
                }
                ForEach(imports) { notebook in
                    ImportedPassages(marks: notebook.marks, item: model.item) { passage in
                        dismiss()
                        model.go(to: passage)
                    }
                }
            }
            .buttonStyle(InklingPressStyle())
            .foregroundStyle(Color(palette.ink))
            .padding(22)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var progress: some View {
        let percent = model.progress.formatted(.percent.precision(.fractionLength(0)))
        let remaining = model.minutesLeft.flatMap { $0 > 0 ? " · \($0) min left" : nil }
        return Text(percent + (remaining ?? ""))
    }

    @ViewBuilder private var readTime: some View {
        if !shelf.historyUnavailable {
            Text("\(readingDuration(shelf.history.seconds(for: model.item.id))) spent reading")
                .foregroundStyle(Color(palette.muted))
                .accessibilityIdentifier("time-in-item")
        }
    }
}
#endif
