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

/// The bar's way to the reading details: how long is left, under the title once the headline has
/// scrolled away.
struct Place: View {
    @AppStorage("inkling.compactReader") private var compactReader = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageEnd) private var end
    @Environment(Shelf.self) private var shelf
    let item: Item
    let model: ReaderModel?
    let palette: Palette
    let show: () -> Void

    var body: some View {
        let text = model?.placeText ?? ReaderModel.placeLabel(item: item, progress: Double(item.progress))
        let headed = model?.headed ?? (ReaderModel.opensAtTitle(item, shelf: shelf) ? 0 : 1)
        Button(action: show) {
            VStack(alignment: .leading, spacing: 0) {
                TitleText(words: item.title, size: .body, ink: palette.ink, lines: 1)
                    .opacity(headed)
                HStack(spacing: Space.tight) {
                    ViewThatFits(in: .horizontal) {
                        Text(text).fixedSize()
                        Text(text.components(separatedBy: " · ").last ?? text)
                    }
                    .font(.inter(.small))
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.touch, value: text)
                    if compactReader && model?.highlights.isEmpty == false {
                        Image(systemName: "highlighter")
                            .font(.inter(.small, weight: .medium))
                            .accessibilityHidden(true)
                    }
                }
                .foregroundStyle(Color(palette.muted))
                .offset(y: -9 * (1 - headed))
                .opacity(end?.flying == true ? 0 : 1)
                .animation(InklingMotion.touch, value: end?.flying)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            // Asks for more than there is, so it gets all the room between the bar's buttons.
            .frame(minWidth: 44, idealWidth: 600, maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
                HStack(alignment: .top, spacing: Space.near) {
                    Text(model.item.title)
                        .font(.serif(.title))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Space.row)
                    if let source, let url = SharedArticle(source)?.url {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        }
                        .accessibilityLabel("Share article link")
                        .accessibilityIdentifier("share-article")
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.inter(.small, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .background(Color(palette.segment), in: .circle)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("close-reading-details")
                }
                if model.chapters > 1 {
                    Text(model.rendered.titles[model.chapter])
                        .font(.serif(.reading))
                        .foregroundStyle(Color(palette.muted))
                }
                ProgressView(value: model.progress)
                    .tint(Color(palette.progress))
                    .padding(.top, Space.inset)
                    .accessibilityHidden(true)
                ViewThatFits {
                    HStack {
                        progress.fixedSize()
                        Spacer(minLength: Space.near)
                        readTime.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: Space.near) { progress; readTime }
                }
                .font(.inter(.small, weight: .medium))
                .monospacedDigit()
                .padding(.top, Space.near)

                if let item = shelf.item(model.item.id) {
                    let archived = shelf.isArchived(item.id)
                    let isLibrary = shelf.isLibraryItem(item)
                    if item.kind == .article && !isLibrary {
                        let archive = Button {
                            shelf.setArchived(item, !archived)
                        } label: {
                            Label(archived ? "Bring back to Inbox" : "Archive article",
                                  systemImage: archived ? "arrow.uturn.backward" : "archivebox")
                                .font(.inter(.body, weight: .medium))
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityIdentifier("archive-from-reader")
                        ViewThatFits(in: .horizontal) {
                            if let source, let url = SharedArticle(source)?.url {
                                let original = Link(destination: url) {
                                    Label("Open original", systemImage: "arrow.up.right")
                                        .font(.inter(.body, weight: .medium))
                                        .frame(minHeight: 44)
                                        .contentShape(.rect)
                                }
                                .accessibilityIdentifier("open-original")
                                HStack(spacing: Space.row) {
                                    archive.fixedSize()
                                    Spacer(minLength: 0)
                                    original.fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 0) { archive; original }
                            } else {
                                archive
                            }
                        }
                        .padding(.top, Space.near)
                    } else {
                        let finished = model.isFinished
                        let completion = Button {
                            model.setFinished(!finished)
                        } label: {
                            Label(
                                finished ? "Mark as Unread" : "Mark as Finished",
                                systemImage: finished ? "book.closed" : "checkmark.circle"
                            )
                            .font(.inter(.body, weight: .medium))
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
                            .font(.inter(.body, weight: .medium))
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .accessibilityIdentifier("archive-from-reader")
                        VStack(alignment: .leading, spacing: 0) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: Space.row) {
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
                                        .font(.inter(.body, weight: .medium))
                                        .frame(minHeight: 44)
                                        .contentShape(.rect)
                                }
                                .accessibilityIdentifier("open-original")
                            }
                        }
                        .padding(.top, Space.near)
                    }
                }
                let imports = shelf.importedNotebooks(for: model.item)
                Text(model.highlights.isEmpty && !imports.isEmpty ? "Imported highlights" : "Highlights")
                    .font(.serif(.title))
                    .padding(.top, Space.inset)
                    .padding(.bottom, Space.near)
                if model.highlights.isEmpty && imports.isEmpty {
                    Text("Select text on the page and tap Highlight.")
                        .font(.inter(.body))
                        .foregroundStyle(Color(palette.muted))
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(model.highlights, id: \.self) { passage in
                            Divider().overlay(Color(palette.hairline))
                            Button {
                                dismiss()
                                model.go(to: passage)
                            } label: {
                                HStack(spacing: Space.inset) {
                                    Text(passage.words)
                                        .font(.serif(.reading))
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(4)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "arrow.up.right")
                                        .font(.inter(.small, weight: .medium))
                                        .foregroundStyle(Color(palette.muted))
                                }
                                .padding(.vertical, Space.row)
                                .settingsRow()
                                .contentShape(.rect)
                            }
                            .accessibilityIdentifier("passage")
                        }
                    }
                }
                if !imports.isEmpty && !model.highlights.isEmpty {
                    Text("Imported highlights")
                        .font(.serif(.title))
                        .padding(.top, Space.inset)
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
            .padding(Space.page)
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
