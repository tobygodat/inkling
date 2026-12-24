import InklingCore
import SwiftUI

extension BookRenderStatus {
    var label: String {
        switch state {
        case .queued: "Queued"
        case .rendering: fraction.formatted(.percent.precision(.fractionLength(0)))
        case .waiting(.power): "Waiting for power"
        case .waiting(.lowPowerMode): "Low Power Mode"
        case .waiting(.heat): "Cooling down"
        case .waiting(.storage): "Low storage"
        case .waiting(.limit): "Storage limit"
        case .waiting(.listening): "Listening"
        case .waiting(.inactive): "Waiting"
        case .paused: "Paused"
        case .finished: "Ready"
        case .stale: "Out of date"
        case .failed: "Stopped"
        }
    }

    var explanation: String? {
        switch state {
        case .queued: "Waiting for the current book to finish."
        case .waiting(.power): "Connect to power to continue."
        case .waiting(.lowPowerMode): "Inkling will continue when Low Power Mode turns off."
        case .waiting(.heat): "Inkling will continue when the device cools down."
        case .waiting(.storage): "Free up space on this device. Inkling keeps 2 GB in reserve."
        case .waiting(.limit): "Remove some book audio to make room under the 4 GB limit."
        case .waiting(.listening): "Preparation will continue when you pause or stop listening."
        case .waiting(.inactive): "Open Inkling to continue."
        case .stale: "The text or voice settings changed. Prepare the book again to replace this copy."
        case .failed(.synthesis): "Couldn’t read a passage. Check the English voices and try again."
        case .failed(.source), .failed(.unavailable): "Couldn’t open this book. Open it again and retry."
        case .failed(.storage): "Couldn’t save the audio. Check the available space and try again."
        case .finished: "Listen from the reader as usual. Inkling will use this copy offline."
        case .paused, .rendering: nil
        }
    }
}

struct BookAudioPanel: View {
    @Environment(\.palette) private var palette
    @Environment(Shelf.self) private var shelf
    @Environment(\.dynamicTypeSize) private var type
    let voice: Narration
    let book: NarrationBook
    let jobs: BookRenderCoordinator
    @State private var removing: String?
    @State private var canceling = false

    var body: some View {
        let id = book.bookID
        let status = jobs.status(for: id, fingerprint: book.fingerprint)
        let others = jobs.bookIDs.filter { $0 != id }
        Text(shelf.item(id)?.title ?? "This book")
            .font(.serif(.reading, mac: 18))
            .lineLimit(2)
        if let status {
            progress(status)
            actions(status)
        } else {
            let subject = book.chapterCount > 1 ? "all \(book.chapterCount.formatted()) chapters" : "the full text"
            Text("Prepare \(subject) on this device while connected to power. Your reading position won’t change.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Prepare while charging") { jobs.start(book) }
                .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
                .disabled(voice.voice == .system || !voice.installed)
                .accessibilityIdentifier("prepare-audio")
        }
        Divider().overlay(Color(palette.hairline))
        Text("About 173 MB per hour, up to 4 GB across books. Non-Latin text uses the system voice as you listen.")
            .voiceFootnote(palette)
        #if os(iOS)
        Text("Keep Inkling open for steady progress. iOS decides when to allow work in the background.")
            .voiceFootnote(palette)
        #else
        Text("Keep Inkling running. Preparation pauses when your Mac sleeps.").voiceFootnote(palette)
        #endif
        if !others.isEmpty {
            Text("Other books").font(.inter(.small, weight: .semibold))
            ForEach(others, id: \.self) { other in
                if let status = jobs.status(for: other) {
                    HStack(spacing: Space.near) {
                        VStack(alignment: .leading, spacing: Space.tight) {
                            Text(shelf.item(other)?.title ?? "Removed book").lineLimit(1)
                            Text("\(status.label) · \(space(status.bytes))").voiceFootnote(palette)
                        }
                        Spacer()
                        Button("Remove") { removing = other }
                            .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                    }
                }
            }
        }
        Color.clear.frame(height: 0)
            .confirmationDialog("Remove book audio?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { target in
                Button("Delete prepared audio") { jobs.remove(target) }
            } message: { target in
                Text("Only the audio for \(shelf.item(target)?.title ?? "this book") will be deleted.")
            }
    }

    private func space(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @ViewBuilder private func progress(_ status: BookRenderStatus) -> some View {
        VStack(alignment: .leading, spacing: Space.near) {
            HStack {
                Text(status.label).font(.inter(.body, weight: .semibold)).accessibilityIdentifier("book-audio-status")
                Spacer()
                Text(space(status.bytes)).voiceFootnote(palette)
            }
            if status.state != .stale {
                ProgressView(value: status.fraction)
                    .tint(Color(palette.ink))
                    .accessibilityLabel("Book audio progress")
                if status.chapterCount > 1 {
                    Text("\(status.finishedChapters) of \(status.chapterCount) chapters ready").voiceFootnote(palette)
                } else if status.state != .finished && status.state != .rendering {
                    Text("\(status.fraction.formatted(.percent.precision(.fractionLength(0)))) prepared").voiceFootnote(palette)
                }
            }
            if let note = status.explanation { Text(note).voiceFootnote(palette) }
        }
    }

    @ViewBuilder private func actions(_ status: BookRenderStatus) -> some View {
        let id = book.bookID
        type.pair(spacing: Space.near) {
            switch status.state {
            case .rendering, .waiting, .queued:
                Button("Pause") { jobs.pause(id) }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
                    .accessibilityIdentifier("pause-audio")
            case .paused, .failed:
                Button(status.state == .paused ? "Resume" : "Retry") { jobs.start(book) }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
                    .disabled(voice.voice == .system || !voice.installed)
                    .accessibilityIdentifier("resume-audio")
            case .stale:
                Button("Prepare again") { jobs.start(book) }
                    .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
                    .disabled(voice.voice == .system || !voice.installed)
                    .accessibilityIdentifier("replace-audio")
            case .finished: EmptyView()
            }
            if status.state == .finished || status.state == .stale {
                Button("Remove audio") { removing = id }
                    .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                    .accessibilityIdentifier("remove-audio")
            } else {
                Button("Cancel") {
                    if status.bytes > 0 { canceling = true }
                    else { jobs.cancel(id) }
                }
                .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                .accessibilityIdentifier("cancel-audio")
                .confirmationDialog("Cancel preparation?", isPresented: $canceling, titleVisibility: .visible) {
                    Button("Cancel and delete audio") { jobs.cancel(id) }
                    Button("Keep preparing", role: .cancel) {}
                } message: {
                    Text("This deletes \(space(status.bytes)) of prepared audio. Pause instead to keep it.")
                }
            }
        }
    }
}
