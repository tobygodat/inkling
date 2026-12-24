import CryptoKit
import Foundation

public enum NarrationVoice: String, Identifiable, CaseIterable, Sendable {
    case system, inkling, heart = "af_heart", michael = "am_michael", bella = "af_bella"
    case sarah = "af_sarah", fenrir = "am_fenrir"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .system: "System"
        case .inkling: "Inkling"
        case .heart: "Heart"
        case .michael: "Michael"
        case .bella: "Bella"
        case .sarah: "Sarah"
        case .fenrir: "Fenrir"
        }
    }
}

/// The only network operation is an explicit, fixed-content voice download. No text,
/// playback history or synthesized audio goes into the library or its sync directory.
public actor NarrationEngine {
    public static let shared = NarrationEngine(directory: root)
    public static var installed: Bool { ready(at: root) }

    private static var root: URL {
        let base = ProcessInfo.processInfo.environment["INKLING_DATA_DIR"].map {
            URL(filePath: $0, directoryHint: .isDirectory)
        } ?? URL.applicationSupportDirectory
        return base.appending(path: "InklingVoices/kokoro-v1", directoryHint: .isDirectory)
    }

    private struct Asset {
        let path: String
        let bytes: Int
        let digest: String

        var name: String { String(path.split(separator: "/").last!) }
        var url: URL {
            URL(string: "https://huggingface.co/onnx-community/Kokoro-82M-v1.0-ONNX/resolve/1939ad2a8e416c0acfeecc08a694d14ef25f2231/" + path)!
        }

        func verified(at file: URL) throws -> Data {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            guard data.count == bytes, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
            else { throw VoiceError.damaged }
            return data
        }
    }

    private static let model = Asset(path: "onnx/model_quantized.onnx", bytes: 92_361_116,
                                     digest: "fbae9257e1e05ffc727e951ef9b9c98418e6d79f1c9b6b13bd59f5c9028a1478")
    private static let voices: [NarrationVoice: Asset] = [
        .heart: Asset(path: "voices/af_heart.bin", bytes: 522240, digest: "d583ccff3cdca2f7fae535cb998ac07e9fcb90f09737b9a41fa2734ec44a8f0b"),
        .michael: Asset(path: "voices/am_michael.bin", bytes: 522240, digest: "1d1f21dd8da39c30705cd4c75d039d265e9bc4a2a93ed09bc9e1b1225eb95ba1"),
        .bella: Asset(path: "voices/af_bella.bin", bytes: 522240, digest: "f69d836209b78eb8c66e75e3cda491e26ea838a3674257e9d4e5703cbaf55c8b"),
        .sarah: Asset(path: "voices/af_sarah.bin", bytes: 522240, digest: "4409fbc125afabacc615d94db5398d847006a737b0247d6892b7a9a0007a2f0a"),
        .fenrir: Asset(path: "voices/am_fenrir.bin", bytes: 522240, digest: "c27989f741f7ee34d273a39d8a595cc0837d35f5ced9a29b7cc162614616df43")
    ]

    private enum VoiceError: LocalizedError {
        case damaged, unavailable
        var errorDescription: String? {
            switch self {
            case .damaged: "Voice files failed verification. Download the voices again."
            case .unavailable: "The voice files aren’t available."
            }
        }
    }

    private let directory: URL
    private var model: Kokoro?
    private var styles: [NarrationVoice: Data] = [:]
    private var installing = false
    private var release: Task<Void, Never>?
    private var recent: [(voice: NarrationVoice, text: String, data: Data)] = []

    init(directory: URL) { self.directory = directory }

    static func ready(at directory: URL) -> Bool {
        ([model] + voices.values).allSatisfy { asset in
            let size = try? directory.appending(path: asset.name).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return size == asset.bytes
        }
    }

    public func install() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        try await install { url, destination in
            let (temp, response) = try await session.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https"
            else { throw VoiceError.unavailable }
            try FileManager.default.moveItem(at: temp, to: destination)
        }
    }

    /// Stage beside the live folder. A canceled download never appears as an available voice.
    func install(fetch: @Sendable (URL, URL) async throws -> Void) async throws {
        guard !installing else { throw VoiceError.unavailable }
        installing = true
        defer { installing = false }
        let files = FileManager.default
        var stage = directory.deletingLastPathComponent().appending(path: ".installing", directoryHint: .isDirectory)
        if files.fileExists(atPath: stage.path) { try files.removeItem(at: stage) }
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: stage) }
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try stage.setResourceValues(attributes)
        for asset in [Self.model] + Self.voices.values {
            try Task.checkCancellation()
            let file = stage.appending(path: asset.name)
            try await fetch(asset.url, file)
            _ = try asset.verified(at: file)
        }
        try Task.checkCancellation()
        try remove()
        try files.moveItem(at: stage, to: directory)
    }

    public func remove() throws {
        release?.cancel()
        clear()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func clear() {
        model = nil
        styles.removeAll()
        recent.removeAll()
        release = nil
    }

    /// Interpolate the embeddings for every sentence length once per session.
    /// Both source voices share the same US English phoneme inventory.
    private func style(for voice: NarrationVoice) throws -> Data {
        if let existing = styles[voice] { return existing }
        let data: Data
        if voice == .inkling {
            let heart = try style(for: .heart)
            let bella = try style(for: .bella)
            let values: [Float] = heart.withUnsafeBytes { a in
                bella.withUnsafeBytes { b in
                    zip(a.bindMemory(to: Float.self), b.bindMemory(to: Float.self)).map { $0 * 0.65 + $1 * 0.35 }
                }
            }
            data = values.withUnsafeBytes { Data($0) }
        } else {
            guard let asset = Self.voices[voice] else { throw VoiceError.unavailable }
            data = try asset.verified(at: directory.appending(path: asset.name))
        }
        styles[voice] = data
        return data
    }

    public func synthesize(_ text: String, voice: NarrationVoice) throws -> Data {
        try Task.checkCancellation()
        guard voice != .system else { throw VoiceError.unavailable }
        release?.cancel()
        defer {
            release = Task { [weak self] in
                try? await Task.sleep(for: .seconds(90))
                if !Task.isCancelled { await self?.clear() }
            }
        }
        if let hit = recent.last(where: { $0.voice == voice && $0.text == text }) { return hit.data }
        if model == nil {
            let file = directory.appending(path: Self.model.name)
            _ = try Self.model.verified(at: file)
            model = try Kokoro.open(path: file.path)
        }
        try Task.checkCancellation()
        let style = try style(for: voice)
        guard let model else { throw VoiceError.unavailable }
        let data = try model.speak(text: text, voice: style)
        try Task.checkCancellation()
        recent.append((voice, text, data))
        while recent.count > 16 || recent.reduce(0, { $0 + $1.data.count }) > 12 * 1024 * 1024 {
            recent.removeFirst()
        }
        return data
    }
}
