// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Which library runs a model.
public enum SpeechEngineKind: Sendable { case parakeet, tinyasr }

/// The speech models offered in Settings and the Welcome checklist (R47). Raw values are stored in settings.json.
public enum SpeechModel: String, Codable, CaseIterable, Sendable {
    case parakeetV3 = "parakeet-tdt-0.6b-v3"
    case tinyasrEnRuUk = "tinyasr-en-ru-uk"
    case tinyasrBgSrHrBsSlMk = "tinyasr-bg-sr-hr-bs-sl-mk"

    public static let `default` = SpeechModel.parakeetV3

    public var engine: SpeechEngineKind { self == .parakeetV3 ? .parakeet : .tinyasr }

    public func title(_ language: AppLanguage) -> String {
        switch self {
        case .parakeetV3: return L.t(.modelParakeet, language)
        case .tinyasrEnRuUk: return L.t(.modelTinyEnRuUk, language)
        case .tinyasrBgSrHrBsSlMk: return L.t(.modelTinyBgSrHrBsSlMk, language)
        }
    }

    /// Picker label with languages and download size (Welcome step 3, R53).
    public func choiceLabel(_ language: AppLanguage) -> String {
        L.f(.modelChoice, language, title(language), downloadMB)
    }

    /// Files Mynah downloads itself (R48). Parakeet is fetched and cached by FluidAudio.
    public var files: [ModelFile] {
        switch self {
        case .parakeetV3: return []
        case .tinyasrEnRuUk: return [TinyASRSource.enRuUk, TinyASRSource.vad]
        case .tinyasrBgSrHrBsSlMk: return [TinyASRSource.bgSrHrBsSlMk, TinyASRSource.vad]
        }
    }

    /// Download size in MB (decimal, as Finder shows it). Parakeet: FluidAudio's CoreML bundle.
    public var downloadMB: Int {
        guard !files.isEmpty else { return 470 }
        return Int((Double(files.reduce(0) { $0 + $1.compressedBytes }) / 1_000_000).rounded())
    }
}

/// One downloadable model file: fetched gzip-compressed, checked, stored unpacked as `name`.
public struct ModelFile: Equatable, Sendable {
    public let name: String
    public let url: URL
    /// SHA-256 of the downloaded .gz file (hex).
    public let sha256: String
    public let compressedBytes: Int
}

/// tinyasr model files, pinned to the commit of the vendored library (vendor/tinyasr/VENDORED_COMMIT):
/// model files are versioned together with the library that reads them.
public enum TinyASRSource {
    public static let commit = "5ee3fa3c24119d34ef9789da3b27111e1c1d40c8"

    static func file(_ name: String, sha256: String, bytes: Int) -> ModelFile {
        ModelFile(
            name: name,
            url: URL(string: "https://raw.githubusercontent.com/dkaraush/tinyasr/\(commit)/models/\(name).gz")!,
            sha256: sha256, compressedBytes: bytes)
    }

    static let enRuUk = file(
        "en-ru-uk.tzf", sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", bytes: 33_400_935)
    static let bgSrHrBsSlMk = file(
        "bg-sr-hr-bs-sl-mk.tzf", sha256: "633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9",
        bytes: 36_792_926)
    static let vad = file(
        "silero_vad.onnx", sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13", bytes: 1_936_861)
}

public enum ModelStorage {
    /// Where Mynah keeps the files of `model` (`support` = ~/Library/Application Support/Mynah).
    public static func directory(for model: SpeechModel, support: URL) -> URL {
        support.appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent("tinyasr", isDirectory: true)
    }
}

/// When a newly chosen model is loaded (R49): at once when idle, after the dictation when busy.
public struct ModelSwitch: Sendable {
    /// What happens to a download still running when another model is chosen — the one place this is decided.
    /// true (owner's decision 2026-12-07, R49): it is cancelled. false would let it finish in the background.
    public static let cancelsDownloadInProgress = true

    private var pending: SpeechModel?

    public init() {}

    /// The model to load now, or nil (nothing changes, or it waits for `finished`).
    public mutating func request(_ model: SpeechModel, active: SpeechModel, busy: Bool) -> SpeechModel? {
        if busy {
            pending = model == active ? nil : model
            return nil
        }
        pending = nil
        return model == active ? nil : model
    }

    /// Call when a dictation is finished: the model chosen meanwhile, if any.
    public mutating func finished(active: SpeechModel) -> SpeechModel? {
        defer { pending = nil }
        return pending == active ? nil : pending
    }
}

/// Runs model loads; whether a load still running is cancelled when the next one starts
/// is `ModelSwitch.cancelsDownloadInProgress`.
@MainActor
public final class ModelLoadQueue {
    private var current: Task<Void, Never>?

    public init() {}

    @discardableResult
    public func start(_ load: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        if ModelSwitch.cancelsDownloadInProgress { current?.cancel() }
        let task = Task { await load() }
        current = task
        return task
    }
}
