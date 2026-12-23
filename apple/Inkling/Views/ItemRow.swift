import ImageIO
import InklingCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The picture says where an item is from, and the titles all start at one edge beside it.
struct ItemRow: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: Item

    /// How wide the pictures are on iPhone, which the page's own name lines up with too.
    static let picture: CGFloat = 42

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
        HStack(alignment: compact && !typeSize.isAccessibilitySize ? .center : .top, spacing: Space.row) {
            RowPicture(
                path: item.kind == .article ? item.icon : item.cover,
                letter: RowPicture.letter(of: item.kind == .article ? item.source ?? item.title : item.title),
                side: Self.picture.mac(compact ? 32 : 40),
                book: item.kind != .article,
                busy: restoring
            )
            VStack(alignment: .leading, spacing: 0) {
                #if os(iOS)
                TitleText(words: item.title, size: .title, ink: palette.ink, lines: titleLines, route: .reader(item.id))
                    .accessibilityRepresentation { Text(item.title) }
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
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
        }
        .padding(.vertical, rowPadding)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var restoring: Bool {
        #if os(iOS)
        shelf.restoringArticles.contains(item.id)
        #else
        false
        #endif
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
            parts = [item.source, time].compactMap(\.self)
            #else
            parts = [item.source, item.readingLength].compactMap(\.self)
            #endif
        case .epub:
            parts = [item.source, item.readingLength ?? "Book"].compactMap(\.self)
        case .pdf:
            parts = [item.source ?? "PDF", item.readingLength].compactMap(\.self)
        }
        guard !parts.isEmpty else { return item.kind == .pdf ? "PDF" : "Book" }
        return parts.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · ")
    }
}

extension Item {
    /// The website, blog or author name for an article, or a book's author.
    var source: String? {
        let raw = kind == .article ? (site ?? author) : author
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    /// Human-readable reading time: "4 min" under an hour, "2h 15m" or "2 hr" at an hour or more.
    fileprivate var readingLength: String? {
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

/// What a row starts with: a book's cover or the icon of an article's site, or else a letter.
struct RowPicture: View {
    @Environment(\.palette) private var palette
    @Environment(\.displayScale) private var displayScale
    let path: String?
    let letter: String
    let side: CGFloat
    var book = false
    var busy = false

    static func letter(of name: String) -> String {
        name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "I"
    }

    var body: some View {
        let slot = path.map(ThumbnailStore.shared.slot(for:))
        // As round as an app's icon at any size.
        let corner = book ? Corner.mark : side * 2 / 7
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            Color(palette.segment)
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("Restoring images and notes")
            } else {
                switch slot?.state {
                case .loading:
                    EmptyView()
                case .loaded(let picture):
                    drawn(picture)
                case .missing, nil:
                    Text(letter)
                        .font(.custom(Fonts.serifSemibold, fixedSize: side * 0.45))
                        .foregroundStyle(Color(palette.ink))
                }
            }
        }
        .frame(width: book ? side - 2 : side, height: book ? (side * 1.3).rounded() : side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(palette.hairline), lineWidth: 0.5) }
        .frame(width: side)
        .accessibilityHidden(!busy)
        .task(id: slot?.needsLoad == true ? path : nil) {
            if let path, slot?.needsLoad == true { await ThumbnailStore.shared.loadIfNeeded(path) }
        }
    }

    @ViewBuilder private func drawn(_ picture: Thumbnail) -> some View {
        let image = Image(decorative: picture.image, scale: 1).resizable()
        if book {
            image.scaledToFill()
        } else {
            // Most sites draw their icon for white. A small one isn't blown up until it blurs, and
            // one with nothing behind it keeps off the edge.
            let most = picture.fills ? side : side * 0.7
            let size = min(most, max(side / 2, 2 * CGFloat(picture.image.width) / displayScale))
            Color.white
            image.scaledToFit().frame(width: size, height: size)
        }
    }
}

nonisolated struct Thumbnail: Sendable {
    let image: CGImage
    /// Whether it reaches its own edges, as a photo does and a mark cut out of nothing doesn't.
    let fills: Bool
}

/// Per-path observable state so each row tracks only its own decoded thumbnail (or negative miss).
@Observable
final class ThumbnailSlot {
    enum State {
        case loading
        case loaded(Thumbnail)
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
                let thumbnail = Thumbnails.decode(path)
                await MainActor.run {
                    ThumbnailStore.shared.finish(path: path, thumbnail: thumbnail)
                }
            }
        }
    }

    func loadIfNeeded(_ path: String) async {
        let slot = slot(for: path)
        guard case .loading = slot.state, !inflight.contains(path) else { return }
        inflight.insert(path)
        defer { inflight.remove(path) }
        let thumbnail = await Task.detached(priority: .utility) {
            Thumbnails.decode(path)
        }.value
        finish(path: path, thumbnail: thumbnail)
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

    private func finish(path: String, thumbnail: Thumbnail?) {
        inflight.remove(path)
        let slot = slot(for: path)
        guard case .loading = slot.state else { return }
        if let thumbnail {
            slot.state = .loaded(thumbnail)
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

    nonisolated static func decode(_ path: String) -> Thumbnail? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) else { return nil }
        // An .ico holds the same icon at several sizes.
        let width = { (index: Int) in (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0 }
        let largest = (0..<CGImageSourceGetCount(source)).max { width($0) < width($1) } ?? 0
        return CGImageSourceCreateThumbnailAtIndex(source, largest, options).map { Thumbnail(image: $0, fills: fills($0)) }
    }

    /// Whether the middle of each edge is painted.
    nonisolated private static func fills(_ image: CGImage) -> Bool {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return true }
        let side = 32
        var alpha = [UInt8](repeating: 0, count: side * side)
        return alpha.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return true }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let middle = side / 2, far = side - 2
            return [(middle, 1), (middle, far), (1, middle), (far, middle)].allSatisfy { bytes[$0.1 * side + $0.0] > 200 }
        }
    }
}
