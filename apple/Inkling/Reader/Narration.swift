#if os(macOS)
import AVFAudio
import Observation
import SwiftUI

@MainActor @Observable
final class Narration: NSObject, AVSpeechSynthesizerDelegate {
    enum State { case idle, playing, paused }

    private(set) var state = State.idle
    private(set) var cue: NSRange?
    var follows = true
    @ObservationIgnored private var synth: AVSpeechSynthesizer?
    @ObservationIgnored private var text: NSAttributedString?
    @ObservationIgnored private var segment = NSRange()
    @ObservationIgnored private(set) var current: AVSpeechUtterance?
    #if DEBUG
    @ObservationIgnored var silent = ProcessInfo.processInfo.environment["INKLING_SILENT_SPEECH"] == "1"
    #endif

    func start(in text: NSAttributedString, at character: Int) {
        stop()
        self.text = text
        follows = true
        speak(from: character)
    }

    func pause() {
        guard state == .playing else { return }
        state = .paused
        current = nil
        synth?.stopSpeaking(at: .immediate)
    }

    func resume() {
        guard state == .paused else { return }
        follows = true
        // Restart the interrupted word, even if pause landed between utterances.
        speak(from: cue?.location ?? segment.location)
    }

    func stop() {
        current = nil
        synth?.stopSpeaking(at: .immediate)
        synth = nil
        text = nil
        cue = nil
        state = .idle
    }

    private func speak(from start: Int) {
        guard let text, let next = Self.next(in: text, from: start) else { stop(); return }
        segment = next
        let utterance = AVSpeechUtterance(string: (text.string as NSString).substring(with: next))
        current = utterance
        state = .playing
        #if DEBUG
        if silent {
            let space = (utterance.speechString as NSString).rangeOfCharacter(from: .whitespacesAndNewlines)
            speaking(NSRange(location: 0, length: min(next.length, space.location)), in: utterance)
            return
        }
        #endif
        if synth == nil {
            synth = AVSpeechSynthesizer()
            synth?.delegate = self
        }
        synth?.speak(utterance)
    }

    /// Keep offsets in TextKit's UTF-16 space. Skipping a picture or a navigation link
    /// starts a new utterance, so every word maps back by adding just one offset.
    private static func next(in text: NSAttributedString, from start: Int) -> NSRange? {
        let words = text.string as NSString
        var index = start
        while index < text.length {
            let rest = NSRange(location: index, length: text.length - index)
            index = words.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, range: rest).location
            guard index < text.length else { return nil }
            var end = min(index + 800, text.length)
            var skip: Int?
            text.enumerateAttributes(in: NSRange(location: index, length: end - index)) { attributes, span, stop in
                if attributes[.attachment] != nil || (attributes[.link] as? URL).map(Renderer.isOwn) == true {
                    if span.location == index { skip = NSMaxRange(span) }
                    end = span.location
                    stop.pointee = true
                }
            }
            if let skip { index = skip; continue }
            let span = NSRange(location: index, length: end - index)
            let newline = words.rangeOfCharacter(from: .newlines, range: span)
            if newline.location != NSNotFound {
                end = newline.location
            } else if span.length == 800 && end < text.length {
                let space = words.rangeOfCharacter(from: .whitespaces, options: .backwards, range: span)
                end = space.location == NSNotFound ? words.rangeOfComposedCharacterSequence(at: end).location : space.location
                if end <= index { end = NSMaxRange(words.rangeOfComposedCharacterSequence(at: index)) }
            }
            return NSRange(location: index, length: end - index)
        }
        return nil
    }

    func speaking(_ range: NSRange, in utterance: AVSpeechUtterance) {
        guard current === utterance, range.length > 0, NSMaxRange(range) <= segment.length else { return }
        cue = NSRange(location: segment.location + range.location, length: range.length)
    }

    func finished(_ utterance: AVSpeechUtterance) {
        guard current === utterance else { return }
        cue = nil
        speak(from: NSMaxRange(segment))
    }

    // Hold on to the identity until the main actor checks it, so a late callback can't
    // match a new utterance allocated at the same address. No properties cross actors.
    private nonisolated struct Identity: @unchecked Sendable {
        let utterance: AVSpeechUtterance
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let id = Identity(utterance: utterance)
        Task { @MainActor [weak self] in self?.speaking(range, in: id.utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = Identity(utterance: utterance)
        Task { @MainActor [weak self] in self?.finished(id.utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = Identity(utterance: utterance)
        Task { @MainActor [weak self] in
            if self?.current === id.utterance { self?.stop() }
        }
    }
}
#endif
