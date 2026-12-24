import InklingCore
import SwiftUI

private func speedLabel(_ rate: Double) -> String {
    rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
}

#if os(iOS)
/// One tap starts at the page or selection. A long press also offers the
/// voices before starting, for a reader preparing to go offline.
struct PhoneListenButton: View {
    let model: ReaderModel?
    @Binding var choosingVoice: Bool

    var body: some View {
        let idle = model?.narration.state ?? .idle == .idle
        Button {
            if idle { model?.listen() } else { choosingVoice = true }
        } label: {
            Image(systemName: idle ? "headphones" : "waveform")
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(InklingPressStyle())
        .disabled(model?.ready != true)
        .accessibilityLabel(idle ? "Listen from here" : "Voice and speed")
        .accessibilityHint(idle ? "Starts at your selection or the top of the page. Hold for voices and speed." : "")
        .accessibilityIdentifier(idle ? "listen" : "voice-settings")
        .contextMenu {
            Button("Voice and speed", systemImage: "waveform") { choosingVoice = true }
            if !idle {
                Button("Listen from here", systemImage: "headphones") { model?.listen() }
            }
        }
    }
}

/// Keep transport within reach when the tabs fold away. The speed button
/// becomes a way back to the voice when a finger scrolls ahead.
struct ListeningBar: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Shelf.self) private var shelf
    let model: ReaderModel
    @Binding var choosingVoice: Bool
    static let height: CGFloat = 60

    var body: some View {
        let voice = model.narration
        if voice.state != .idle, !shelf.asker.composing {
            HStack(spacing: 0) {
                if voice.follows {
                    Button { choosingVoice = true } label: {
                        Text(speedLabel(voice.rate))
                            .monospacedDigit()
                            .frame(width: 64, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Voice and speed")
                    .accessibilityValue("\(voice.voice.title), \(speedLabel(voice.rate))")
                    .accessibilityIdentifier("listening-speed")
                } else {
                    Button { voice.follows = true } label: {
                        Text("Follow")
                            .foregroundStyle(Color(palette.navigation))
                            .frame(width: 64, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Follow narration")
                    .accessibilityIdentifier("follow-listening")
                }
                Spacer(minLength: 0)
                ListeningTransport(voice: voice, palette: palette)
                Spacer(minLength: 0)
                Button(action: voice.stop) {
                    Image(systemName: "xmark")
                        .frame(width: 64, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Stop listening")
                .accessibilityIdentifier("stop-listening")
            }
            .font(.inter(.body, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(Color(palette.ink))
            .buttonStyle(InklingPressStyle())
            .frame(maxWidth: PhoneTabDock.maxWidth)
            .padding(.horizontal, Space.near)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background {
                Color(palette.ground)
                    .overlay(alignment: .top) { FooterFade(ground: Color(palette.ground)) }
            }
            .padding(.bottom, model.chromeHidden ? 0 : PhoneTabDock.tabClearance)
            .animation(reduceMotion ? nil : InklingMotion.place, value: model.chromeHidden)
            .transition(.opacity)
        }
    }
}
#endif

struct ListeningTransport: View {
    let voice: Narration
    let palette: Palette

    var body: some View {
        let paused = voice.state == .paused
        HStack(spacing: Space.row.mac(0)) {
            control("Previous sentence", "backward.end.fill", id: "previous-sentence", action: voice.previous)
            control(paused ? "Resume" : "Pause", paused ? "play.fill" : "pause.fill",
                    id: paused ? "resume-listening" : "pause-listening", primary: true) {
                if paused { voice.resume() } else { voice.pause() }
            }
            control("Next sentence", "forward.end.fill", id: "next-sentence", action: voice.next)
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
    }

    private func control(_ label: String, _ symbol: String, id: String, primary: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if primary && voice.isPreparing && voice.state == .playing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color(primary ? palette.ground : palette.ink))
                } else {
                    Image(systemName: symbol)
                        .symbol(.title, weight: .medium, mac: 14)
                }
            }
            #if os(iOS)
            .frame(width: 44, height: 44)
            .foregroundStyle(Color(primary ? palette.ground : palette.ink))
            .background { if primary { Circle().fill(Color(palette.ink)) } }
            #else
            .frame(width: 30, height: 28)
            #endif
            .contentShape(.rect)
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .help(label)
    }
}

/// The same settings in a phone sheet and a Mac popover. Choosing a system
/// voice never initiates a download.
struct VoiceSettings: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Bindable var voice: Narration
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.row) {
            #if os(iOS)
            HStack {
                Text("Voice and speed").font(.serif(.title))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.inter(.small, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Color(palette.segment), in: .circle)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(InklingPressStyle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("close-voice-settings")
            }
            #endif
            VStack(spacing: Space.tight.mac(12)) {
                voiceRow
                InklingStepper(label: "Speed", valueText: speedLabel(voice.rate),
                               value: $voice.rate, range: 0.75...2, step: 0.05)
                    .accessibilityIdentifier("speech-rate")
            }
            Divider().overlay(Color(palette.hairline))
            if let notice = voice.notice {
                Text(notice)
                    .font(.inter(.small))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("voice-notice")
            }
            downloads
        }
        .font(.inter(.body, mac: 14))
        .foregroundStyle(Color(palette.ink))
        .padding(Space.page)
        .onDisappear { voice.notice = nil }
    }

    @ViewBuilder private var voiceRow: some View {
        if voice.installed {
            #if os(iOS)
            settingsMenu("Voice", value: voice.voice.title, palette: palette) {
                voicePicker
            }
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
            ForEach(NarrationVoice.allCases) { option in
                Text(option.title).tag(option)
            }
        }
    }

    @ViewBuilder private var downloads: some View {
        if voice.isInstalling {
            HStack(spacing: Space.row) {
                ProgressView().controlSize(.small).tint(Color(palette.ink))
                Text("Downloading voices…").font(.inter(.small))
                Spacer()
                Button("Cancel", action: voice.cancelInstall)
                    .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                    .accessibilityIdentifier("cancel-voice-download")
            }
        } else if voice.installed {
            Text("Five English voices and the Inkling blend are available offline.")
                .font(.inter(.small))
                .foregroundStyle(Color(palette.muted))
            Button("Remove downloaded voices") { removing = true }
                .buttonStyle(InklingSecondaryButtonStyle(compact: true))
                .accessibilityIdentifier("remove-voices")
                .confirmationDialog("Remove downloaded voices?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove voices", action: voice.removeVoices)
                } message: {
                    Text("Inkling will use the system voice. You can download the voices again.")
                }
        } else {
            Text("Kokoro reads aloud on this device. Download five voices from Hugging Face once to listen offline.")
                .font(.inter(.small))
                .foregroundStyle(Color(palette.muted))
                .fixedSize(horizontal: false, vertical: true)
            Button("Download English voices · 95 MB", action: voice.install)
                .buttonStyle(InklingPrimaryButtonStyle(compact: true))
                .accessibilityIdentifier("download-voices")
        }
    }
}
