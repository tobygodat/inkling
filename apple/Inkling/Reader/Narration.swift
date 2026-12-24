import AVFAudio
import Foundation
import InklingCore
import NaturalLanguage
import Observation

@MainActor @Observable
final class Narration: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    enum State { case idle, playing, paused }

    private(set) var state = State.idle
    private(set) var cue: NSRange?
    private(set) var isPreparing = false
    var follows = true

    private let voices: NarrationVoices
    var installed: Bool { voices.installed }
    var isInstalling: Bool { voices.isInstalling }
    var voice: NarrationVoice {
        get { voices.voice }
        set { voices.select(newValue) }
    }
    var rate: Double {
        get { voices.rate }
        set { voices.setRate(newValue) }
    }
    var notice: String? {
        get { voices.notice }
        set { voices.notice = newValue }
    }

    func install() { voices.install() }
    func cancelInstall() { voices.cancelInstall() }
    func removeVoices() { voices.remove() }

    @ObservationIgnored private var plan: NarrationPlan?
    @ObservationIgnored private var segment: NarrationSegment?
    @ObservationIgnored private var synth: AVSpeechSynthesizer?
    @ObservationIgnored private(set) var current: AVSpeechUtterance?
    @ObservationIgnored private(set) var player: AVAudioPlayer?
    @ObservationIgnored private var rendering: Task<Void, Never>?
    @ObservationIgnored private var gap: Task<Void, Never>?
    @ObservationIgnored private var ahead: (segment: NarrationSegment, audio: Result<Data, Error>?)?
    #if os(iOS)
    @ObservationIgnored private var session: NarrationSession?
    #endif
    #if DEBUG
    @ObservationIgnored var silent = ProcessInfo.processInfo.environment["INKLING_SILENT_SPEECH"] == "1"
    #else
    private let silent = false
    #endif

    init(voices: NarrationVoices = .shared) {
        self.voices = voices
        super.init()
    }

    isolated deinit { stop() }

    func start(in text: NSAttributedString, at character: Int, title: String = "Inkling") {
        stop()
        let plan = NarrationPlan(text)
        guard let first = plan.next(from: character) else { return }
        voices.active?.stop()
        voices.active = self
        self.plan = plan
        notice = nil
        follows = true
        state = .playing
        #if os(iOS)
        if !silent { session = NarrationSession(self, title: title) }
        #endif
        if activate() { select(first) }
    }

    private func activate() -> Bool {
        #if os(iOS)
        do { try session?.activate() }
        catch {
            stop()
            notice = "Couldn’t start audio. \(error.localizedDescription)"
            return false
        }
        #endif
        return true
    }

    func pause() {
        guard state == .playing else { return }
        state = .paused
        if gap != nil {
            advance()
        } else if current != nil {
            // AVSpeechSynthesizer can lose a paused utterance on an interruption. Resume
            // from its last announced word using the corresponding position in the page.
            current = nil
            synth?.stopSpeaking(at: .immediate)
            if let cue, let remaining = plan?.next(from: cue.location) { segment = remaining }
        } else if !silent {
            player?.pause()
        }
        #if os(iOS)
        session?.pause()
        #endif
    }

    func resume() {
        guard state == .paused else { return }
        follows = true
        state = .playing
        if activate() { play() }
    }

    func stop() {
        reset()
        synth?.delegate = nil
        synth = nil
        plan = nil
        segment = nil
        cue = nil
        state = .idle
        if voices.active === self { voices.active = nil }
        #if os(iOS)
        session?.close()
        session = nil
        #endif
    }

    func previous() {
        guard let segment else { return }
        follows = true
        select(plan?.previous(before: segment.range.location) ?? segment)
    }

    func next() {
        guard state != .idle else { return }
        follows = true
        advance()
    }

    func voiceChanged() {
        guard let segment else { return }
        if gap != nil {
            // The last sentence has already finished. Discard the old voice's lookahead.
            guard let next = plan?.next(from: NSMaxRange(segment.range)) else { stop(); return }
            select(next)
        } else if current != nil, let cue, let remaining = plan?.next(from: cue.location) {
            select(remaining)
        } else {
            select(segment)
        }
    }

    func rateChanged() {
        player?.rate = Float(rate)
        if current != nil, let cue, let remaining = plan?.next(from: cue.location) {
            select(remaining)
        }
        #if os(iOS)
        session?.update()
        #endif
    }

    private func reset(keepingRender: Bool = false) {
        gap?.cancel()
        gap = nil
        if current != nil {
            current = nil
            synth?.stopSpeaking(at: .immediate)
        }
        player?.delegate = nil
        if !silent { player?.stop() }
        player = nil
        if !keepingRender {
            rendering?.cancel()
            rendering = nil
        }
        ahead = nil
        isPreparing = false
    }

    private func select(_ target: NarrationSegment) {
        reset()
        segment = target
        cue = target.range
        play()
    }

    private func play() {
        guard state == .playing, !isPreparing, let segment else { return }
        if let player {
            guard silent || player.play() else { failed(); return }
            if ahead == nil, let next = plan?.next(from: NSMaxRange(segment.range)), !Self.needsSystem(next) {
                ahead = (next, nil)
                render(next)
            }
        } else if voice == .system || Self.needsSystem(segment) {
            speak(segment)
        } else {
            isPreparing = true
            render(segment)
        }
    }

    // These Kokoro voices speak English. Let the system pick a suitable local voice for
    // other scripts, then return to the chosen narrator for the next English sentence.
    private static func needsSystem(_ segment: NarrationSegment) -> Bool {
        segment.spoken.range(of: #"[\p{Letter}&&[^\p{Latin}]]"#, options: .regularExpression) != nil
    }

    // At most one native render is in flight. When playback catches up, promote that same
    // request to the current sentence, whether its WAV is ready or still being generated.
    private func render(_ part: NarrationSegment) {
        rendering = Task { [weak self, source = voices.source, voice] in
            guard !Task.isCancelled else { return }
            let result: Result<Data, Error>
            do { result = .success(try await source.synthesize(part.spoken, voice: voice)) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            self.rendering = nil
            if self.ahead != nil {
                self.ahead?.audio = result
            } else {
                self.load(result)
            }
        }
    }

    private func load(_ audio: Result<Data, Error>) {
        isPreparing = false
        do {
            let player = try AVAudioPlayer(data: audio.get())
            player.enableRate = true
            player.rate = Float(rate)
            player.delegate = self
            self.player = player
            play()
        } catch {
            failed()
        }
    }

    private func failed() {
        let name = voice.title
        voice = .system
        notice = "Couldn’t play \(name). Switched to the system voice."
    }

    private func speak(_ part: NarrationSegment) {
        let utterance = AVSpeechUtterance(string: part.spoken)
        if Self.needsSystem(part), let language = NLLanguageRecognizer.dominantLanguage(for: part.spoken) {
            utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate)
        current = utterance
        if silent {
            let words = part.spoken as NSString
            let space = words.rangeOfCharacter(from: .whitespacesAndNewlines)
            speaking(NSRange(location: 0, length: min(words.length, space.location)), in: utterance)
            return
        }
        if synth == nil {
            synth = AVSpeechSynthesizer()
            synth?.delegate = self
        }
        synth?.speak(utterance)
    }

    func speaking(_ range: NSRange, in utterance: AVSpeechUtterance) {
        guard current === utterance, let segment, range.length > 0,
              NSMaxRange(range) <= segment.spoken.utf16.count else { return }
        cue = segment.sourceRange(for: range)
    }

    func finished(_ utterance: AVSpeechUtterance) {
        guard current === utterance else { return }
        current = nil
        completed()
    }

    func finished(_ audio: AVAudioPlayer, successfully: Bool) {
        guard player === audio else { return }
        player = nil
        if successfully { completed() } else { failed() }
    }

    private func completed() {
        guard !silent, state == .playing, let segment, segment.pause > 0 else { advance(); return }
        let seconds = segment.pause / rate
        gap = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        guard let segment else { return }
        if let ahead {
            reset(keepingRender: true)
            self.segment = ahead.segment
            cue = ahead.segment.range
            if let audio = ahead.audio { load(audio) }
            else { isPreparing = true }
        } else if let next = plan?.next(from: NSMaxRange(segment.range)) {
            select(next)
        } else {
            stop()
        }
    }

    // Hold the object alive until its identity is checked on the main actor. A queued callback
    // cannot then refer to a new utterance or player allocated at the same address.
    private nonisolated struct Identity<Value: AnyObject>: @unchecked Sendable {
        let value: Value
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let id = Identity(value: utterance)
        Task { @MainActor [weak self] in self?.speaking(range, in: id.value) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = Identity(value: utterance)
        Task { @MainActor [weak self] in self?.finished(id.value) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = Identity(value: utterance)
        Task { @MainActor [weak self] in
            if self?.current === id.value { self?.stop() }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = Identity(value: player)
        Task { @MainActor [weak self] in self?.finished(id.value, successfully: flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = Identity(value: player)
        Task { @MainActor [weak self] in self?.finished(id.value, successfully: false) }
    }
}
