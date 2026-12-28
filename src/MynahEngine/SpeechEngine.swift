// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import Foundation
import MynahCore

/// One dictation's live text (display only: the pasted text comes from `transcribe`).
public protocol LivePreview: AnyObject, Sendable {
    /// Thread-safe; call from the audio tap with 16 kHz mono Float32 buffers, in order.
    func feed(_ buffer: AVAudioPCMBuffer)
    func stop() async
}

/// Starts a live preview synchronously (recording must not wait for an actor hop).
public typealias LiveStarter = @Sendable (_ onText: @escaping @Sendable (String) -> Void) -> LivePreview

/// A speech model the app and CLI can load, transcribe with and stream from (R1, R47).
public protocol SpeechEngine: Actor {
    var isReady: Bool { get }
    /// Downloads what is missing (progress 0…1), then loads the model.
    func load(progress: (@Sendable (Double) -> Void)?) async throws
    /// 16 kHz mono float samples → raw transcript (the final pass).
    func transcribe(samples: [Float]) async throws -> String
    /// The same pass with the words heard unsure (R58, 0.8.5); a model without word confidences marks none.
    func recognize(samples: [Float]) async throws -> Recognition
    func transcribe(file url: URL) async throws -> String
    /// nil until `load()` succeeded.
    func liveStarter() -> LiveStarter?
    /// Recognition languages for the next pass and live session, primary first (R57, R61); [] = all. Parakeet has no
    /// such option.
    nonisolated func setLanguages(_ codes: [String])
}

extension SpeechEngine {
    public nonisolated func setLanguages(_ codes: [String]) {}

    public func recognize(samples: [Float]) async throws -> Recognition {
        Recognition(text: try await transcribe(samples: samples))
    }
}

public enum SpeechEngines {
    public static let sampleRate: Double = 16_000

    /// `support`: ~/Library/Application Support/Mynah (tinyasr files go to its Models/tinyasr).
    public static func make(_ model: SpeechModel, support: URL) -> any SpeechEngine {
        switch model.engine {
        case .parakeet: return ParakeetEngine()
        case .tinyasr: return TinyASREngine(model: model, directory: ModelStorage.directory(for: model, support: support))
        }
    }
}

public enum EngineError: Error, LocalizedError {
    case notLoaded
    case load(String)
    case download(Int)
    public var errorDescription: String? {
        switch self {
        case .notLoaded: return L.t(.errModelNotLoaded)
        case .load(let reason): return reason
        case .download(let status): return "HTTP \(status)"
        }
    }
}

extension LiveSession: LivePreview {}

extension ParakeetEngine: SpeechEngine {
    public func liveStarter() -> LiveStarter? {
        liveSessions.map { factory in { @Sendable onText in factory.start(onText: onText) } }
    }
}

/// Reads any audio file as 16 kHz mono Float32 samples.
public enum AudioFileReader {
    public static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechEngines.sampleRate,
                                   channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw EngineError.load("unsupported audio format") }
        try file.read(into: input)
        let capacity = AVAudioFrameCount(Double(input.frameLength) * target.sampleRate / file.processingFormat.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed { status.pointee = .endOfStream; return nil }
            consumed = true
            status.pointee = .haveData
            return input
        }
        if let error { throw error }
        guard let channel = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }
}
