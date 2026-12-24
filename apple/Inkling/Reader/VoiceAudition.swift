import AVFAudio
import Foundation
import InklingCore
import Observation

/// Preview never changes the selected narrator, the page cue, or Now Playing.
/// Pause the book once, then let the reader explicitly resume it.
@MainActor @Observable
final class VoiceAudition {
    private(set) var sample: String?
    private(set) var preparing = false
    @ObservationIgnored private var output: AVAudioPlayer?
    @ObservationIgnored private var speech: AVSpeechSynthesizer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private weak var library: NarrationVoices?

    func play(_ take: NarrationTake, id: String, library: NarrationVoices, silent: Bool) {
        stop()
        self.library = library
        library.active?.pause()
        library.books?.listening = true
        library.notice = nil
        sample = id
        preparing = true
        task = Task {
            defer { if !Task.isCancelled { stop() } }
            do {
                if take.voice == .system {
                    guard !silent else { return }
                    let synth = AVSpeechSynthesizer()
                    speech = synth
                    let utterance = AVSpeechUtterance(string: take.text)
                    utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(library.rate)
                    synth.speak(utterance)
                    preparing = false
                    repeat { try await Task.sleep(for: .milliseconds(120)) } while synth.isSpeaking
                } else {
                    let data = try await library.source.synthesize(take)
                    try Task.checkCancellation()
                    let player = try AVAudioPlayer(data: data)
                    player.enableRate = true
                    player.rate = Float(library.rate)
                    preparing = false
                    guard !silent else { return }
                    #if os(iOS)
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .spokenAudio)
                    try session.setActive(true)
                    #endif
                    output = player
                    guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
                    while player.isPlaying { try await Task.sleep(for: .milliseconds(80)) }
                }
            } catch {
                if !Task.isCancelled { library.notice = "Couldn’t play this preview. Try a different spelling or voice." }
            }
        }
    }

    func stop() {
        guard sample != nil else { return }
        task?.cancel()
        task = nil
        output?.stop()
        #if os(iOS)
        if output != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
        output = nil
        speech?.stopSpeaking(at: .immediate)
        speech = nil
        preparing = false
        sample = nil
        library?.books?.listening = library?.active?.state == .playing
        library = nil
    }
}
