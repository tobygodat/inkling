import CryptoKit
import Foundation
import InklingCore

/// Keep a cast with its book. Automatic parts depend on the printed name,
/// never on which chapter was played first or the current pronunciation.
nonisolated struct BookCast: Codable, Equatable {
    enum Part: Codable, Hashable {
        case narrator
        case voice(NarrationVoice)
    }

    private static let voices: [NarrationVoice] = [.bella, .michael, .sarah, .fenrir, .heart]
    var enabled = false
    var parts: [String: Part] = [:]
    private(set) var leads: [String] = []
    private var aliases: [String: String] = [:]

    init(enabled: Bool = false, parts: [String: Part] = [:]) {
        self.enabled = enabled
        self.parts = parts
    }

    /// Save the billing order once. Seeking, changing a spelling or opening the
    /// editor in a later chapter must never reshuffle the main characters.
    mutating func enable(speakers: [String]) {
        enabled = true
        guard leads.isEmpty else { return }
        let names = speakers.map { $0.lowercased() }
        // A bare surname and a single longer spelling can share a part.
        // “Mr. Bennet” and “Mrs. Bennet” make “Bennet” ambiguous, so never
        // join either one. A manual choice for an alias always wins.
        let groups = Dictionary(grouping: names) { $0.split(separator: " ").last }
        for (last, names) in groups where names.count == 2 {
            guard let last, names.contains(String(last)) else { continue }
            aliases[names[1]] = names[0]
        }
        leads = Array(names.filter { aliases[$0] == nil }.prefix(Self.voices.count))
    }

    func voice(for speaker: String, narrator: NarrationVoice) -> NarrationVoice {
        guard enabled, narrator != .system else { return narrator }
        let printed = speaker.lowercased()
        let name = aliases[printed] ?? printed
        switch parts[printed] ?? parts[name] {
        case .narrator: return narrator
        case .voice(let voice): return voice == .system ? narrator : voice
        case nil:
            // Keep a spare voice for the one part that would otherwise
            // collide with the narrator. Other characters keep their voices.
            let slot = leads.firstIndex(of: name)
                ?? SHA256.hash(data: Data(name.utf8)).prefix(4).reduce(0) { $0 * 256 + Int($1) }
            let assigned = Self.voices[slot % Self.voices.count]
            return assigned == narrator ? .inkling : assigned
        }
    }
}

nonisolated struct Narrator: Codable, Equatable {
    let voice: NarrationVoice
    let design: VoiceDesign
}

/// A point-in-time recipe for a plan. Only the audio-affecting settings of this
/// book participate in its cache key. Saved presets can be renamed independently.
nonisolated struct NarrationProfile: Codable, Equatable {
    let narrator: Narrator
    let cast: BookCast
    let readings: [String: String]

    var usesCast: Bool { cast.enabled && narrator.voice != .system }

    func take(for phrase: NarrationPhrase, text: String, pause: UInt32) -> NarrationTake {
        let voice = phrase.speaker.map { cast.voice(for: $0, narrator: narrator.voice) } ?? narrator.voice
        let design = voice == narrator.voice ? narrator.design : VoiceDesign()
        return NarrationTake(text, voice: voice, design: design, pace: phrase.pace, gainDB: phrase.gainDb, pauseMS: pause)
    }

    func fingerprint(of textID: String) -> String {
        // Bump with changes to direction, normalization, blending or mastering.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let choices = (try? encoder.encode(self)) ?? Data()
        return "\(NarrationEngine.packID)/performance-1/\(textID)/" + SHA256.hash(data: choices).base64
    }
}

nonisolated extension SHA256.Digest {
    var base64: String { Data(self).base64EncodedString() }
}

/// Names and corrections live outside the synced library and device backups.
/// They survive removing the public model pack.
nonisolated struct NarrationPreferences: Codable, Equatable {
    var designs: [String: VoiceDesign] = [:]
    var presets: [String: Narrator] = [:]
    var readings: [String: String] = [:]
    var casts: [String: BookCast] = [:]

    static var file: URL {
        let base = ProcessInfo.processInfo.environment["INKLING_DATA_DIR"].map {
            URL(filePath: $0, directoryHint: .isDirectory)
        } ?? URL.applicationSupportDirectory
        return base.appending(path: "InklingVoices/preferences/narration.json")
    }

    static func read(from file: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: file.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    func save(to file: URL) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    static func trim(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func key(_ value: String) -> String {
        trim(value).lowercased().replacingOccurrences(of: "’", with: "'")
    }

    static func valid(_ term: String, reading: String) -> Bool {
        let term = trim(term), sound = trim(reading)
        return term.count <= 64 && term.split(separator: " ").count <= 8
            && term.contains(where: { $0.isLetter || $0.isNumber })
            && sound.utf16.count <= 64 && sound.contains(where: \.isLetter)
            && sound.allSatisfy { $0.isLetter || " .’'-".contains($0) }
    }

    mutating func changeReading(_ original: String?, to term: String, pronounced sound: String) {
        if let original { readings[original] = nil }
        if let same = readings.keys.first(where: { Self.key($0) == Self.key(term) }) { readings[same] = nil }
        readings[Self.trim(term)] = Self.trim(sound)
    }
}
