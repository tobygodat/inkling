import ImageIO
import InklingCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The site mark stays beside the name even when an article also has a photo.
struct ItemRow: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: Item

    var body: some View {
        let compact = shelf.density == .compact
        #if os(iOS)
        let rowPadding = compact ? Space.row : Space.inset
        let titleLines = typeSize.isAccessibilitySize ? nil : (compact ? 2 : 3)
        #else
        let titleSize: CGFloat = compact ? 16.5 : 18
        let rowPadding: CGFloat = compact ? 10 : 14
        let titleLines = compact ? 1 : 2
        #endif
        HStack(alignment: compact ? .center : .top, spacing: Space.row.mac(14)) {
            VStack(alignment: .leading, spacing: 0) {
                #if os(iOS)
                TitleText(words: item.title, size: .title, ink: palette.ink, lines: titleLines, route: .reader(item.id))
                    .accessibilityRepresentation { Text(item.title) }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                #else
                Text(item.title)
                    .font(.serif(titleSize, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color(palette.ink))
                    .lineLimit(titleLines)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                #endif

                if !compact, let excerpt {
                    Text(excerpt)
                        .font(.inter(.body, mac: 13.5))
                        .foregroundStyle(Color(palette.muted))
                        .lineLimit(1)
                        .padding(.top, Space.tight.mac(5))
                }

                HStack(alignment: typeSize.isAccessibilitySize ? .lastTextBaseline : .center, spacing: Space.near) {
                    if item.kind == .article {
                        #if os(iOS)
                        if shelf.restoringArticles.contains(item.id) {
                            ProgressView().controlSize(.mini).frame(width: 16, height: 16)
                                .accessibilityLabel("Restoring images and notes")
                        } else {
                            SiteMark(path: item.icon, initial: initial(of: source ?? item.title))
                        }
                        #else
                        SiteMark(path: item.icon, initial: initial(of: source ?? item.title))
                        #endif
                    }
                    Text(meta)
                        .font(.inter(.small))
                        .foregroundStyle(Color(palette.muted))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        #if os(iOS)
                        .truncationMode(.middle)
                        #endif
                        .multilineTextAlignment(.leading)
                    Progress(item: item, ink: Color(palette.progress), track: Color(palette.muted).opacity(0.25))
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .padding(.top, compact ? Space.tight : Space.near)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.kind == .article {
                if let path = item.picture {
                    ArticlePicture(path: path, side: compact ? 44 : 68)
                }
            } else {
                BookCover(coverPath: item.cover, letter: initial(of: item.title), compact: compact)
            }
        }
        .padding(.vertical, rowPadding)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func initial(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "I"
    }

    /// The website, blog or author name for an article, or a book's author.
    private var source: String? {
        let raw = item.kind == .article ? (item.site ?? item.author) : item.author
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private var excerpt: String? {
        guard let excerpt = item.excerpt?.trimmingCharacters(in: .whitespacesAndNewlines), !excerpt.isEmpty else { return nil }
        return excerpt
    }

    /// Source next to reading length, e.g. "Daring Fireball · 4 min" or "Jane Austen · 8h 40m".
    private var meta: String {
        let parts: [String]
        switch item.kind {
        case .article:
            #if os(iOS)
            let time = item.inProgress
                ? item.remainingTime(at: Double(item.progress)) : item.readingLength
            parts = [source, time].compactMap(\.self)
            #else
            parts = [source, item.readingLength].compactMap(\.self)
            #endif
        case .epub:
            parts = [source, item.readingLength ?? "Book"].compactMap(\.self)
        case .pdf:
            parts = [source ?? "PDF", item.readingLength].compactMap(\.self)
        }
        guard !parts.isEmpty else { return item.kind == .pdf ? "PDF" : "Book" }
        return parts.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · ")
    }
}

private extension Item {
    /// Human-readable reading time: "4 min" under an hour, "2h 15m" or "2 hr" at an hour or more.
    var readingLength: String? {
        guard let minutes else { return nil }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours)h \(rest)m"
    }
}

/// The progress indicator and Inbox filter use the same thresholds.
private struct Progress: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: Item
    let ink: Color
    let track: Color

    var body: some View {
        if item.isFinished {
            Image(systemName: "checkmark")
                .symbol(.small, weight: .semibold, mac: 11)
                .foregroundStyle(ink.opacity(0.7))
                .accessibilityLabel("Finished")
        } else if item.inProgress {
            #if os(iOS)
            let fraction = CGFloat(item.progress)
            HStack(spacing: Space.tight) {
                ZStack {
                    Circle().stroke(track, lineWidth: 1.5)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 11, height: 11)
                Text(item.progress, format: .percent.precision(.fractionLength(0)))
                    .font(.inter(.small, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink)
                    .contentTransition(reduceMotion ? .opacity : .numericText())
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int((item.progress * 100).rounded())) percent read")
            #else
            Capsule()
                .fill(track)
                .frame(width: 26, height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(ink).frame(width: max(3, 26 * CGFloat(item.progress)), height: 3)
                }
                .accessibilityLabel("\(Int(item.progress * 100)) percent read")
            #endif
        }
    }
}

private struct SiteMark: View {
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 16
    let path: String?
    let initial: String

    var body: some View {
        let slot = path.map(ThumbnailStore.shared.slot(for:))
        let side = min(24, size)
        let shape = RoundedRectangle(cornerRadius: side / 4, style: .continuous)
        ZStack {
            if case .loaded(let image) = slot?.state {
                Color.white
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Color(palette.navigation).opacity(0.12)
                Text(initial)
                    .font(.custom(Fonts.interSemibold, fixedSize: side * 0.68))
                    .foregroundStyle(Color(palette.navigation))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(palette.hairline), lineWidth: 0.5) }
        .accessibilityHidden(true)
        .task(id: slot?.needsLoad == true ? path : nil) {
            if let path, slot?.needsLoad == true { await ThumbnailStore.shared.loadIfNeeded(path) }
        }
    }
}

private struct ArticlePicture: View {
    @Environment(\.palette) private var palette
    let path: String
    let side: CGFloat

    var body: some View {
        let slot = ThumbnailStore.shared.slot(for: path)
        let radius = side > 44 ? Corner.card.mac(10) : Corner.card - Space.tight
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            switch slot.state {
            case .loaded(let image):
                #if os(iOS)
                RowPicture(path: path, image: image, radius: radius, edge: palette.hairline)
                    .frame(width: side, height: side)
                #else
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(Color(palette.hairline), lineWidth: 0.5) }
                #endif
            case .loading:
                shape.fill(Color(palette.segment)).frame(width: side, height: side)
            case .missing:
                EmptyView()
            }
        }
        .accessibilityHidden(true)
        .task(id: slot.needsLoad ? path : nil) {
            if slot.needsLoad { await ThumbnailStore.shared.loadIfNeeded(path) }
        }
    }
}

private struct BookCover: View {
    @Environment(\.palette) private var palette
    let coverPath: String?
    let letter: String
    let compact: Bool

    var body: some View {
        let width: CGFloat = compact ? 34 : 48
        let height: CGFloat = compact ? 46 : 68
        let radius: CGFloat = 4
        let coverSlot = coverPath.map(ThumbnailStore.shared.slot(for:))
        Group {
            if case .loaded(let image) = coverSlot?.state {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipShape(.rect(cornerRadius: radius))
                    .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color(palette.hairline), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
            } else {
                placeholder(width: width, height: height, radius: radius, fontSize: compact ? 16 : 22)
            }
        }
        .task(id: coverSlot?.needsLoad == true ? coverPath : nil) {
            if let coverPath, coverSlot?.needsLoad == true {
                await ThumbnailStore.shared.loadIfNeeded(coverPath)
            }
        }
    }

    private func placeholder(width: CGFloat, height: CGFloat, radius: CGFloat, fontSize: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(palette.isDark ? Color.white.opacity(0.09) : Color(palette.segment))
            Text(letter)
                .font(.serif(fontSize, weight: .semibold, relativeTo: .headline))
                .foregroundStyle(Color(palette.ink))
        }
        .frame(width: width, height: height)
        .overlay {
            shape.strokeBorder(
                palette.isDark ? Color.white.opacity(0.14) : Color(palette.hairline),
                lineWidth: 0.5
            )
        }
    }
}

/// Per-path observable state so each row tracks only its own decoded thumbnail (or negative miss).
@Observable
final class ThumbnailSlot {
    enum State {
        case loading
        case loaded(CGImage)
        case missing
    }

    var state: State = .loading

    var needsLoad: Bool {
        if case .loading = state { true } else { false }
    }
}

/// Pictures for the rows, decoded once at the size a row draws them, off the full-size files.
/// `ThumbnailStore` itself is non-observable; each path owns an independent `ThumbnailSlot`, so
/// decoding thumbnail A invalidates only the row displaying A, and failed/missing files are cached
/// as `.missing` without ever re-decoding. Decoded images are bounded by an LRU cap and purged
/// on iOS memory warnings so large libraries never grow memory unboundedly.
final class ThumbnailStore {
    static let shared = ThumbnailStore()
    private let maxLoaded = 150
    private var slots: [String: ThumbnailSlot] = [:]
    private var loadedOrder: [String] = []
    private var inflight: Set<String> = []
    #if os(iOS)
    private var memoryWarningObserver: (any NSObjectProtocol)?
    #endif

    private init() {
        #if os(iOS)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clearCache()
            }
        }
        #endif
    }

    func slot(for path: String) -> ThumbnailSlot {
        if let existing = slots[path] {
            if case .loaded = existing.state {
                touchLoaded(path)
            }
            return existing
        }
        let slot = ThumbnailSlot()
        slots[path] = slot
        return slot
    }

    func warm(_ paths: [String]) {
        var seen = Set<String>()
        var pending: [String] = []
        for path in paths {
            guard pending.count < maxLoaded else { break }
            guard seen.insert(path).inserted, !inflight.contains(path) else { continue }
            if let existing = slots[path] {
                if case .loading = existing.state {
                    pending.append(path)
                }
            } else {
                slots[path] = ThumbnailSlot()
                pending.append(path)
            }
        }
        guard !pending.isEmpty else { return }
        for path in pending { inflight.insert(path) }
        Task.detached(priority: .utility) {
            for path in pending {
                let cgImage = Thumbnails.decode(path)
                await MainActor.run {
                    ThumbnailStore.shared.finish(path: path, cgImage: cgImage)
                }
            }
        }
    }

    func loadIfNeeded(_ path: String) async {
        let slot = slot(for: path)
        guard case .loading = slot.state, !inflight.contains(path) else { return }
        inflight.insert(path)
        defer { inflight.remove(path) }
        let cgImage = await Task.detached(priority: .utility) {
            Thumbnails.decode(path)
        }.value
        finish(path: path, cgImage: cgImage)
    }

    /// A repair can put the file back at the very same path.
    func retryMissing() {
        for slot in slots.values {
            if case .missing = slot.state { slot.state = .loading }
        }
    }

    func clearCache() {
        for slot in slots.values {
            if case .loaded = slot.state {
                slot.state = .loading
            }
        }
        slots = slots.filter { inflight.contains($0.key) }
        loadedOrder.removeAll()
    }

    private func finish(path: String, cgImage: CGImage?) {
        inflight.remove(path)
        let slot = slot(for: path)
        guard case .loading = slot.state else { return }
        if let cgImage {
            slot.state = .loaded(cgImage)
            touchLoaded(path)
            evictIfNeeded()
        } else {
            slot.state = .missing
        }
    }

    private func touchLoaded(_ path: String) {
        if loadedOrder.last == path { return }
        if let index = loadedOrder.firstIndex(of: path) {
            loadedOrder.remove(at: index)
        }
        loadedOrder.append(path)
    }

    private func evictIfNeeded() {
        while loadedOrder.count > maxLoaded {
            let oldest = loadedOrder.removeFirst()
            if let slot = slots[oldest] {
                slot.state = .loading
                if !inflight.contains(oldest) {
                    slots.removeValue(forKey: oldest)
                }
            }
        }
    }
}

enum Thumbnails {
    static func warm(_ paths: [String]) {
        ThumbnailStore.shared.warm(paths)
    }

    nonisolated static func decode(_ path: String) -> CGImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
