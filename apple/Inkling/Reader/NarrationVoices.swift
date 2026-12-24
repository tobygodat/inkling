import Foundation
import InklingCore
import Observation

nonisolated protocol NarrationSource: Sendable {
    @MainActor var voicesInstalled: Bool { get }
    func install() async throws
    func remove() async throws
    func synthesize(_ take: NarrationTake) async throws -> Data
}

extension NarrationEngine: NarrationSource {
    nonisolated var voicesInstalled: Bool { Self.installed }
}

/// An open reader owns its position. Every tab shares the voices and the single audio output.
@MainActor @Observable
final class NarrationVoices {
    static let shared = NarrationVoices(source: NarrationEngine.shared, defaults: .standard,
                                        preferencesFile: NarrationPreferences.file)
    private static let voiceKey = "inkling.narration.voice"
    private static let rateKey = "inkling.narration.rate"

    let source: any NarrationSource
    let audition = VoiceAudition()
    var books: BookRenderCoordinator?
    private let defaults: UserDefaults
    private let preferencesFile: URL?
    private(set) var preferences = NarrationPreferences()
    private var unreadable = false
    @ObservationIgnored weak var active: Narration?
    @ObservationIgnored private var operation: Task<Void, Never>?
    private(set) var installed: Bool
    private(set) var isInstalling = false
    private(set) var voice: NarrationVoice
    private(set) var rate: Double
    var notice: String?

    init(source: any NarrationSource, defaults: UserDefaults, preferencesFile: URL? = nil) {
        self.source = source
        self.defaults = defaults
        self.preferencesFile = preferencesFile
        let available = source.voicesInstalled
        installed = available
        let saved = defaults.string(forKey: Self.voiceKey).flatMap(NarrationVoice.init(rawValue:))
        voice = available ? saved ?? .heart : .system
        let speed = defaults.double(forKey: Self.rateKey)
        rate = (0.75...2).contains(speed) ? speed : 1
        if let preferencesFile {
            do { preferences = try NarrationPreferences.read(from: preferencesFile) }
            catch {
                unreadable = true
                notice = "Couldn’t read your voice settings. The saved file is untouched."
            }
        }
    }

    var narrator: Narrator {
        Narrator(voice: voice, design: preferences.designs[voice.id] ?? VoiceDesign())
    }

    func profile(for book: String?) -> NarrationProfile {
        let cast = book.flatMap { preferences.casts[$0] } ?? BookCast()
        return NarrationProfile(narrator: narrator, cast: cast.enabled ? cast : BookCast(),
                                readings: preferences.readings)
    }

    /// Commit an edit together. On a full disk keep the previous choices and
    /// the audio that matches them, including the voice of an active session.
    @discardableResult
    func edit(selecting newVoice: NarrationVoice? = nil,
              _ change: (inout NarrationPreferences) -> Void) -> Bool {
        let before = profile(for: active?.book?.bookID)
        var updated = preferences
        change(&updated)
        do {
            if let preferencesFile, updated != preferences {
                if unreadable { throw CocoaError(.fileReadCorruptFile) }
                try updated.save(to: preferencesFile)
            }
        } catch {
            notice = "Couldn’t save this change. Your previous settings are still in place."
            return false
        }
        notice = nil
        preferences = updated
        if let newVoice, newVoice != voice, newVoice == .system || installed {
            voice = newVoice
            defaults.set(voice.id, forKey: Self.voiceKey)
        }
        if before != profile(for: active?.book?.bookID) {
            audition.stop()
            active?.voiceChanged()
        }
        return true
    }

    func select(_ value: NarrationVoice) {
        guard value != voice, value == .system || installed else { return }
        edit(selecting: value) { _ in }
    }

    func setRate(_ value: Double) {
        let speed = min(max(0.75, value), 2)
        guard speed != rate else { return }
        rate = speed
        defaults.set(speed, forKey: Self.rateKey)
        active?.rateChanged()
    }

    func install() {
        guard operation == nil, !installed else { return }
        notice = nil
        isInstalling = true
        operation = Task {
            defer {
                installed = source.voicesInstalled
                isInstalling = false
                operation = nil
            }
            do {
                try Task.checkCancellation()
                try await source.install()
                try Task.checkCancellation()
                installed = true
                select(.heart)
            } catch {
                if !Task.isCancelled { notice = "Couldn’t install the voices. \(error.localizedDescription)" }
            }
        }
    }

    func cancelInstall() {
        if isInstalling { operation?.cancel() }
    }

    func remove() {
        guard operation == nil, installed else { return }
        notice = nil
        audition.stop()
        select(.system)
        installed = false
        operation = Task {
            if let books {
                await books.restore().value
                for id in books.bookIDs { await books.remove(id).value }
            }
            do { try await source.remove() }
            catch { notice = "Couldn’t remove the voices. \(error.localizedDescription)" }
            installed = source.voicesInstalled
            operation = nil
        }
    }
}
