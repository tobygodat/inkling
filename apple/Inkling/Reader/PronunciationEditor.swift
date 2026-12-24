import InklingCore
import SwiftUI

struct PronunciationEditor: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    let voice: Narration
    @State private var editing: String?
    @State private var term = ""
    @State private var sound = ""
    private enum Input { case term, sound }
    @FocusState private var focused: Input?

    private var duplicate: Bool {
        voice.voices.preferences.readings.keys.contains {
            $0 != editing && NarrationPreferences.key($0) == NarrationPreferences.key(term)
        }
    }

    var body: some View {
        let readings = voice.voices.preferences.readings
        let valid = NarrationPreferences.valid(term, reading: sound)
        let narrator = voice.voices.narrator
        let take = NarrationTake(NarrationPreferences.trim(sound) + ".", voice: narrator.voice, design: narrator.design)
        Text("Use a spelling that sounds right. Inkling matches whole words across your library and leaves the page unchanged.")
            .voiceFootnote(palette)
        VStack(alignment: .leading, spacing: Space.near) {
            VoiceField("As written", text: $term, id: "pronunciation-term")
                .focused($focused, equals: .term)
                .onSubmit { focused = .sound }
            VoiceField("Say it like", text: $sound, id: "pronunciation-sound")
                .focused($focused, equals: .sound)
                .onSubmit { focused = nil }
            if duplicate {
                Text("This term is already saved. Select it below to edit it.").voiceFootnote(palette)
            } else if !valid && !term.isEmpty && !sound.isEmpty {
                Text("Use up to eight words and 64 characters per field. Spell the sound with letters, spaces or hyphens.")
                    .voiceFootnote(palette)
            }
        }
        type.pair(spacing: Space.near) {
            AuditionButton(voice: voice, take: take, id: "pronunciation", label: "Listen")
                .disabled(!valid).opacity(valid ? 1 : Opacity.disabled)
            Spacer(minLength: 0)
            if editing != nil {
                Button("Cancel") { clear() }
                    .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
            }
            Button(editing == nil ? "Add" : "Save") {
                if voice.voices.edit({ $0.changeReading(editing, to: term, pronounced: sound) }) { clear() }
            }
            .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
            .disabled(!valid || duplicate)
            .accessibilityIdentifier("save-pronunciation")
        }
        Divider().overlay(Color(palette.hairline))
        if readings.isEmpty {
            Text("For example, write “Caoimhe” and say it like “Keeva”.")
                .font(.serif(.reading, mac: 16)).fixedSize(horizontal: false, vertical: true)
        }
        LazyVStack(spacing: Space.near) {
            ForEach(readings.keys.sorted(), id: \.self) { key in
                HStack(spacing: Space.near) {
                    Button {
                        editing = key
                        term = key
                        sound = readings[key] ?? ""
                        focused = .term
                    } label: {
                        VStack(alignment: .leading, spacing: Space.tight) {
                            Text(key).font(.serif(.reading, mac: 17))
                            Text(readings[key] ?? "").voiceFootnote(palette)
                        }
                        .frame(maxWidth: .infinity, minHeight: Space.rowHeight.mac(40), alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityHint("Edit pronunciation")
                    .accessibilityIdentifier("pronunciation-\(key)")
                    Button {
                        if voice.voices.edit({ $0.readings[key] = nil }), editing == key { clear() }
                    } label: {
                        Image(systemName: "trash")
                            .frame(width: Space.rowHeight.mac(32), height: Space.rowHeight.mac(32))
                            .contentShape(.rect)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityLabel("Remove pronunciation for \(key)")
                    .help("Remove pronunciation")
                }
            }
        }
    }

    private func clear() {
        voice.voices.audition.stop()
        editing = nil
        term = ""
        sound = ""
        focused = nil
    }
}
