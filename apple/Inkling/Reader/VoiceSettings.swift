import InklingCore
import SwiftUI

/// One reader panel on both platforms. Only the overview needs space in
/// the reader itself; the editors take its place without covering the page.
struct VoiceSettings: View {
    #if os(macOS)
    static let compact = true
    #else
    static let compact = false
    #endif

    enum Page: String, CaseIterable {
        case overview = "Voice and speed"
        case design = "Voice design"
        case cast = "Character voices"
        case words = "Pronunciations"
        case book = "Book audio"
    }

    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Bindable var voice: Narration
    @State private var page: Page
    @State private var removing = false

    init(voice: Narration, page: Page = .overview) {
        self.voice = voice
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(spacing: Space.near) {
            header
                .padding(.horizontal, Space.page)
                .padding(.top, Space.inset)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.row.mac(15)) {
                    if let notice = voice.notice {
                        Text(notice)
                            .font(.inter(.small))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("voice-notice")
                    }
                    switch page {
                    case .overview: overview
                    case .design: VoiceDesigner(voice: voice) { page = .overview }
                    case .cast: CastEditor(voice: voice)
                    case .words: PronunciationEditor(voice: voice)
                    case .book:
                        if let book = voice.book, let jobs = voice.voices.books {
                            BookAudioPanel(voice: voice, book: book, jobs: jobs)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.group)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(page)
        }
        .font(.inter(.body, mac: 14))
        .foregroundStyle(Color(palette.ink))
        .tint(Color(palette.ink))
        #if os(macOS)
        .frame(width: 384, height: height)
        #endif
        .onChange(of: page) { voice.voices.audition.stop() }
        .onDisappear {
            voice.voices.audition.stop()
            voice.notice = nil
        }
    }

    #if os(macOS)
    var height: CGFloat {
        switch page {
        case .overview: voice.installed ? 408 : 306
        case .design: 498
        case .cast: 374
        case .words: 396
        case .book: 418
        }
    }
    #endif

    private var header: some View {
        HStack(spacing: Space.near) {
            if page != .overview {
                headerButton("Back", symbol: "chevron.left", id: "voice-back") {
                    page = .overview
                }
            }
            Text(page.rawValue)
                .font(.serif(.title, mac: 21))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            headerButton("Close", symbol: "xmark", id: "close-voice-settings") { dismiss() }
        }
    }

    private func headerButton(_ label: String, symbol: String, id: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.inter(.small, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(Color(palette.segment), in: .circle)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: Space.rowHeight.mac(30), height: Space.rowHeight.mac(30))
                .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .help(label)
    }

    @ViewBuilder private var overview: some View {
        let profile = voice.voices.narrator
        let choices = voice.voices.preferences
        VStack(spacing: Space.tight.mac(13)) {
            voiceRow
            InklingStepper(label: "Speed", valueText: voice.rate.formatted(.number.precision(.fractionLength(0...2))) + "×",
                           value: $voice.rate, range: 0.75...2, step: 0.05)
                .accessibilityIdentifier("speech-rate")
        }
        rule
        if voice.installed && voice.voice == .system {
            Text("Choose an English voice to design a narrator, add a cast or prepare book audio.")
                .voiceFootnote(palette)
        }
        VStack(spacing: 0) {
            if voice.voice != .system {
                let saved = choices.presets.keys.sorted().first { choices.presets[$0] == profile }
                row(.design, symbol: "slider.horizontal.3", value: saved ?? (profile.design == VoiceDesign() ? "Original" : "Custom"))
                if let book = voice.book {
                    row(.cast, symbol: "person.2", value: choices.casts[book.bookID]?.enabled == true ? "On" : "Off")
                }
            }
            row(.words, symbol: "textformat.abc", value: choices.readings.isEmpty ? "" : "\(choices.readings.count)")
            if let book = voice.book, let jobs = voice.voices.books,
               voice.voice != .system || jobs.status(for: book.bookID) != nil {
                let status = jobs.status(for: book.bookID, fingerprint: book.fingerprint)
                row(.book, symbol: "book.closed", value: status?.label ?? "Prepare")
            }
        }
        rule
        downloads
    }

    private var rule: some View { Divider().overlay(Color(palette.hairline)) }

    private func row(_ target: Page, symbol: String, value: String) -> some View {
        Button { page = target } label: {
            HStack(spacing: Space.row) {
                Image(systemName: symbol)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: type.isAccessibilitySize ? 32 : Space.group)
                    .accessibilityHidden(true)
                Text(target.rawValue).layoutPriority(1)
                Spacer(minLength: 0)
                Text(value).foregroundStyle(Color(palette.muted)).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.inter(.small, weight: .medium))
                    .foregroundStyle(Color(palette.muted))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Space.rowHeight.mac(38))
            .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .accessibilityLabel(target.rawValue)
        .accessibilityValue(value)
        .accessibilityIdentifier("voice-\(String(describing: target))")
    }

    @ViewBuilder private var voiceRow: some View {
        if voice.installed {
            #if os(iOS)
            settingsMenu("Voice", value: voice.voice.title, palette: palette) { voicePicker }
                .accessibilityIdentifier("narration-voice")
            #else
            HStack {
                Text("Voice")
                Spacer()
                voicePicker.labelsHidden().pickerStyle(.menu).fixedSize()
                    .accessibilityIdentifier("narration-voice")
            }
            #endif
        } else {
            HStack {
                Text("Voice")
                Spacer()
                Text(NarrationVoice.system.title).foregroundStyle(Color(palette.muted))
            }
            .settingsRow()
        }
    }

    private var voicePicker: some View {
        Picker("Voice", selection: $voice.voice) {
            ForEach(NarrationVoice.allCases) { option in Text(option.title).tag(option) }
        }
    }

    @ViewBuilder private var downloads: some View {
        if voice.isInstalling {
            HStack(spacing: Space.row) {
                ProgressView().controlSize(.small).tint(Color(palette.ink))
                Text("Downloading voices…").font(.inter(.small))
                Spacer()
                Button("Cancel", action: voice.cancelInstall)
                    .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                    .accessibilityIdentifier("cancel-voice-download")
            }
        } else if voice.installed {
            Button("Remove downloaded voices") { removing = true }
                .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                .accessibilityIdentifier("remove-voices")
                .confirmationDialog("Remove downloaded voices and book audio?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove voices and audio", action: voice.removeVoices)
                } message: {
                    Text("Inkling will use the system voice. Your designs, casts and pronunciations will stay.")
                }
        } else {
            Text("Read offline with five English voices and the Inkling blend. Only the voice files come from Hugging Face.")
                .voiceFootnote(palette)
            Button("Download English voices · 95 MB", action: voice.install)
                .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
                .accessibilityIdentifier("download-voices")
        }
    }
}

extension View {
    func voiceFootnote(_ palette: Palette) -> some View {
        font(.inter(.small, mac: 13))
            .foregroundStyle(Color(palette.muted))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Reused for a voice design, a character and an unsaved pronunciation.
struct AuditionButton: View {
    @Environment(\.palette) private var palette
    let voice: Narration
    let take: NarrationTake
    let id: String
    var label = "Play sample"
    var compact = false

    var body: some View {
        let audition = voice.voices.audition
        let current = audition.sample == id
        let title = current ? "Stop sample" : label
        Button {
            if current { audition.stop() }
            else { audition.play(take, id: id, library: voice.voices, silent: voice.silent) }
        } label: {
            HStack(spacing: Space.near) {
                if current && audition.preparing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: current ? "stop.fill" : "play.fill")
                        .font(.inter(.small))
                }
                if !compact { Text(title).font(.inter(.body, weight: .medium, mac: 13)) }
            }
            .padding(.horizontal, compact ? 0 : Space.inset)
            .frame(minWidth: Space.rowHeight.mac(32), minHeight: Space.rowHeight.mac(32))
            .background(Color(palette.segment), in: .capsule)
            .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier("audition-\(id)")
        .help(title)
    }
}
