import InklingCore
import SwiftUI

struct VoiceDesigner: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    let voice: Narration
    let done: () -> Void
    @State private var base: NarrationVoice
    @State private var draft: VoiceDesign
    @State private var name = ""

    init(voice: Narration, done: @escaping () -> Void) {
        self.voice = voice
        self.done = done
        _base = State(initialValue: voice.voice)
        _draft = State(initialValue: voice.voices.narrator.design)
    }

    private var preview: NarrationTake {
        NarrationTake("Beyond the last bend, the river opened to the sea.", voice: base, design: draft)
    }

    var body: some View {
        let presets = voice.voices.preferences.presets
        let title = NarrationPreferences.trim(name)
        let narrator = Narrator(voice: base, design: draft)
        VStack(alignment: .leading, spacing: Space.near) {
            HStack(spacing: Space.near) {
                AuditionButton(voice: voice, take: preview, id: "design", label: "Hear \(base.title)")
                Spacer()
                Button("Reset") {
                    draft = VoiceDesign()
                    name = ""
                    apply()
                }
                .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                .accessibilityIdentifier("reset-design")
            }
            Text("“\(preview.text)”")
                .font(.serif(.reading, mac: 16))
                .foregroundStyle(Color(palette.muted))
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: Space.near.mac(12)) {
            tone("Warmth", value: $draft.warmth)
            tone("Brightness", value: $draft.brightness)
            tone("Character", value: $draft.character, from: 0)
            Text("Character blends a little of \(base.companion.title) into \(base.title).")
                .voiceFootnote(palette)
        }
        Divider().overlay(Color(palette.hairline))
        VStack(alignment: .leading, spacing: Space.near) {
            if !presets.isEmpty {
                Menu {
                    ForEach(presets.keys.sorted(), id: \.self) { saved in
                        Button(saved) {
                            guard let preset = presets[saved] else { return }
                            name = saved
                            base = preset.voice
                            draft = preset.design
                            voice.voices.audition.stop()
                        }
                    }
                } label: {
                    Label("Saved voices", systemImage: "waveform")
                        .frame(minHeight: Space.rowHeight.mac(26))
                }
                .accessibilityIdentifier("saved-designs")
            }
            type.pair(spacing: Space.near) {
                VoiceField("Name (optional)", text: $name, id: "voice-name")
                let action = title.isEmpty || presets[title] == narrator ? "Use voice" : presets[title] == nil ? "Save voice" : "Update voice"
                Button(action) {
                    if voice.voices.edit(selecting: base, { settings in
                        settings.designs[base.id] = draft
                        if !title.isEmpty { settings.presets[title] = narrator }
                    }) { done() }
                }
                .disabled(title.count > 48)
                .buttonStyle(InklingPrimaryButtonStyle(compact: VoiceSettings.compact))
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("save-design")
            }
            if title.count > 48 {
                Text("Choose a shorter name.").voiceFootnote(palette)
            } else if let saved = presets[title] {
                if saved != narrator { Text("Update “\(title)” or choose a new name to keep both designs.").voiceFootnote(palette) }
                Button("Forget “\(title)”") {
                    if voice.voices.edit({ $0.presets[title] = nil }) { name = "" }
                }
                .buttonStyle(InklingSecondaryButtonStyle(compact: VoiceSettings.compact))
                .accessibilityIdentifier("delete-design")
            }
        }
    }

    private func apply() {
        voice.voices.edit(selecting: base) { $0.designs[base.id] = draft }
    }

    private func tone(_ title: String, value: Binding<Int>, from minimum: Double = -100) -> some View {
        let amount = value.wrappedValue
        let number = amount == 0 ? "0" : (amount > 0 && minimum < 0 ? "+" : "") + "\(amount)"
        return VStack(spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text(number).monospacedDigit().foregroundStyle(Color(palette.muted))
            }
            .accessibilityHidden(true)
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: minimum...100, step: 5, onEditingChanged: { dragging in
                if !dragging && voice.voices.audition.sample == "design" {
                    voice.voices.audition.play(preview, id: "design", library: voice.voices, silent: voice.silent)
                }
            })
            .frame(minHeight: Space.rowHeight.mac(24))
            .accessibilityLabel(title)
            .accessibilityValue(number)
            .accessibilityIdentifier("design-\(title.lowercased())")
        }
    }
}

struct VoiceField: View {
    @Environment(\.palette) private var palette
    let title: String
    @Binding var text: String
    let id: String

    init(_ title: String, text: Binding<String>, id: String) {
        self.title = title
        self._text = text
        self.id = id
    }

    var body: some View {
        TextField(title, text: $text, prompt: palette.prompt(title))
            .textFieldStyle(.plain)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .padding(.horizontal, Space.row)
            .frame(minHeight: Space.rowHeight.mac(34))
            .background(Color(palette.segment), in: .rect(cornerRadius: Corner.card))
            .accessibilityLabel(title)
            .accessibilityIdentifier(id)
    }
}
