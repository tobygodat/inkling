import Foundation
import InklingCore
import Observation

nonisolated protocol NarrationSource: Sendable {
    @MainActor var voicesInstalled: Bool { get }
    func install() async throws
    func remove() async throws
    func synthesize(_ text: String, voice: NarrationVoice) async throws -> Data
}

extension NarrationEngine: NarrationSource {
    nonisolated var voicesInstalled: Bool { Self.installed }
}

/// An open reader owns its position. Every tab shares the voices and the single audio output.
@MainActor @Observable
final class NarrationVoices {
    static let shared = NarrationVoices(source: NarrationEngine.shared, defaults: .standard)
    private static let voiceKey = "inkling.narration.voice"
    private static let rateKey = "inkling.narration.rate"

    let source: any NarrationSource
    private let defaults: UserDefaults
    @ObservationIgnored weak var active: Narration?
    @ObservationIgnored private var operation: Task<Void, Never>?
    private(set) var installed: Bool
    private(set) var isInstalling = false
    private(set) var voice: NarrationVoice
    private(set) var rate: Double
    var notice: String?

    init(source: any NarrationSource, defaults: UserDefaults) {
        self.source = source
        self.defaults = defaults
        let available = source.voicesInstalled
        installed = available
        let saved = defaults.string(forKey: Self.voiceKey).flatMap(NarrationVoice.init(rawValue:))
        voice = available ? saved ?? .heart : .system
        let speed = defaults.double(forKey: Self.rateKey)
        rate = (0.75...2).contains(speed) ? speed : 1
    }

    func select(_ value: NarrationVoice) {
        guard value != voice, value == .system || installed else { return }
        notice = nil
        voice = value
        defaults.set(value.rawValue, forKey: Self.voiceKey)
        active?.voiceChanged()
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
        select(.system)
        installed = false
        operation = Task {
            do { try await source.remove() }
            catch { notice = "Couldn’t remove the voices. \(error.localizedDescription)" }
            installed = source.voicesInstalled
            operation = nil
        }
    }
}
