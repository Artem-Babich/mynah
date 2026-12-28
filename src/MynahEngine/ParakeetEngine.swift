// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import FluidAudio
import Foundation
import MynahCore

/// Parakeet TDT 0.6b v3 (multilingual, 25 languages incl. Russian) via FluidAudio / CoreML.
public actor ParakeetEngine {
    public static let sampleRate: Double = 16_000

    private var manager: AsrManager?
    private var models: AsrModels?

    public init() {}

    public var isReady: Bool { manager != nil }

    public static var modelDirectory: URL { AsrModels.defaultCacheDirectory(for: .v3) }

    /// Downloads the model on first run (~0.5 GB, cached afterwards) and loads it.
    public func load(progress: (@Sendable (Double) -> Void)? = nil) async throws {
        if manager != nil { return }
        let models = try await AsrModels.downloadAndLoad(
            version: .v3,
            progressHandler: { p in progress?(p.fractionCompleted) }
        )
        let m = AsrManager(config: .default)
        try await m.loadModels(models)
        manager = m
        self.models = models
    }

    /// Available once `load()` succeeded.
    public var liveSessions: LiveSessionFactory? { models.map { LiveSessionFactory(models: $0) } }

    /// 16 kHz mono float samples → raw transcript.
    public func transcribe(samples: [Float]) async throws -> String {
        guard let manager else { throw EngineError.notLoaded }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(samples, decoderState: &state).text
    }

    /// With the words below `WordConfidence.threshold` (0.8.5): FluidAudio gives each token's probability.
    public func recognize(samples: [Float]) async throws -> Recognition {
        let (text, words) = try await words(samples: samples)
        return Recognition(text: text, uncertain: WordConfidence.recognition(words).uncertain)
    }

    /// The pass's text and its words with their confidences (`mynah-cli words`).
    public func words(samples: [Float]) async throws -> (text: String, words: [(text: String, conf: Double?)]) {
        guard let manager else { throw EngineError.notLoaded }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(samples, decoderState: &state)
        return (result.text, WordConfidence.words(fromTokens: (result.tokenTimings ?? []).map { ($0.token, Double($0.confidence)) }))
    }

    public func transcribe(file url: URL) async throws -> String {
        guard let manager else { throw EngineError.notLoaded }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        return try await manager.transcribe(url, decoderState: &state).text
    }

    public enum EngineError: Error, LocalizedError {
        case notLoaded
        public var errorDescription: String? { L.t(.errModelNotLoaded) }
    }
}
