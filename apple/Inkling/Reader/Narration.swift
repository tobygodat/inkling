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

    let voices: NarrationVoices
    @ObservationIgnored private(set) var book: NarrationBook?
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
    private struct Upcoming {
        let segment: NarrationSegment
        var audio: Result<AVAudioPlayer, Error>?
        var warmed = false
    }
    @ObservationIgnored private var ahead: [Upcoming] = []
    #if os(iOS)
    @ObservationIgnored private var session: NarrationSession?
    #endif
    #if DEBUG
    @ObservationIgnored var silent = ProcessInfo.processInfo.environment["INKLING_SILENT_SPEECH"] == "1"
    #else
    let silent = false
    #endif

    init(voices: NarrationVoices = .shared) {
        self.voices = voices
        super.init()
    }

    isolated deinit { stop() }

    func attach(id: String, rendered: Rendered) {
        book = NarrationBook(id: id, rendered: rendered, voices: voices)
    }

    func start(in text: NSAttributedString, at character: Int, title: String = "Inkling") {
        stop()
        voices.audition.stop()
        let plan = NarrationPlan(text, profile: voices.profile(for: book?.bookID))
        guard let first = plan.next(from: character) else { return }
        voices.active?.stop()
        voices.active = self
        self.plan = plan
        notice = nil
        follows = true
        state = .playing
        voices.books?.listening = true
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
        voices.books?.listening = false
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
        voices.audition.stop()
        voices.books?.listening = true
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
        if voices.active === self {
            voices.active = nil
            voices.books?.listening = voices.audition.sample != nil
        }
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
        guard let segment, let text = plan?.text else { return }
        let offset = gap != nil ? NSMaxRange(segment.range) : (cue ?? segment.range).location
        let updated = NarrationPlan(text, profile: voices.profile(for: book?.bookID))
        guard let next = updated.next(from: offset) else { stop(); return }
        plan = updated
        select(next)
    }

    func rateChanged() {
        player?.rate = Float(rate)
        fillBuffer()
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
            ahead.removeAll()
        }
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
            fillBuffer()
        } else if segment.needsSystem {
            speak(segment)
        } else {
            isPreparing = true
            render(segment)
        }
    }

    /// One long sentence usually suffices. Short exchanges can outrun synthesis,
    /// so aim for four seconds at the requested speed, up to three takes. Only
    /// warm the immediate successor, and never buffer past a system passage.
    private func fillBuffer() {
        guard state == .playing, player != nil, let segment else { return }
        var seconds = 0.0
        for i in ahead.indices {
            guard case .success(let ready)? = ahead[i].audio else { return }
            if i == 0, !silent, !ahead[i].warmed {
                ahead[i].warmed = ready.prepareToPlay()
            }
            seconds += ready.duration
        }
        guard ahead.count < 3, seconds < 4 * rate, rendering == nil else { return }
        let last = ahead.last?.segment ?? segment
        guard let next = plan?.next(from: NSMaxRange(last.range)), !next.needsSystem else { return }
        ahead.append(Upcoming(segment: next))
        render(next)
    }

    // At most one native render is in flight. When playback catches up, promote that same
    // request to the current sentence, whether its WAV is ready or still being generated.
    private func render(_ part: NarrationSegment) {
        let id = book?.bookID, fingerprint = book?.fingerprint
        rendering = Task { [weak self, source = voices.source, books = voices.books] in
            guard !Task.isCancelled else { return }
            let result: Result<AVAudioPlayer, Error>
            do {
                let data: Data
                if let id, let fingerprint,
                   let audio = await books?.audio(bookID: id, fingerprint: fingerprint, key: part.take.key) {
                    data = audio
                } else {
                    try Task.checkCancellation()
                    data = try await source.synthesize(part.take)
                }
                try Task.checkCancellation()
                let player = try AVAudioPlayer(data: data)
                player.enableRate = true
                result = .success(player)
            } catch { result = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            self.rendering = nil
            if let last = self.ahead.indices.last {
                self.ahead[last].audio = result
                self.fillBuffer()
            } else {
                self.load(result)
            }
        }
    }

    private func load(_ audio: Result<AVAudioPlayer, Error>) {
        isPreparing = false
        do {
            let player = try audio.get()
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
        if voice != .system, let language = NLLanguageRecognizer.dominantLanguage(for: part.spoken) {
            utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                             AVSpeechUtteranceDefaultSpeechRate * Float(rate) * part.take.pace)
        utterance.volume = min(1, 0.9 * pow(10, part.take.gainDB / 20))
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
        // Neural buffers already contain the directed breath.
        if successfully { advance() } else { failed() }
    }

    private func completed() {
        guard !silent, state == .playing, let segment, segment.take.pauseMS > 0 else { advance(); return }
        let seconds = Double(segment.take.pauseMS) / 1000 / rate
        gap = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        guard let segment else { return }
        if !ahead.isEmpty {
            let next = ahead.removeFirst()
            reset(keepingRender: true)
            self.segment = next.segment
            cue = next.segment.range
            if let audio = next.audio { load(audio) }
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
