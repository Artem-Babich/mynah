// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import CTinyASR
import Foundation
import MynahCore

/// Loaded tinyasr models; freed when the engine and every live session using them are gone.
final class TinyModels: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { tinyasr_free(pointer) }
}

/// The recognition languages, primary first (R57, R61); set from the main actor, read when a pass or live session starts.
final class LanguageChoice: @unchecked Sendable {
    private let lock = NSLock()
    private var codes: [String] = []
    var value: [String] {
        get { lock.withLock { codes } }
        set { lock.withLock { codes = newValue } }
    }
}

/// tinyasr Zipformer models (vendor/tinyasr, GPL-3.0-or-later): small, downloaded on first use (R48, R50).
public actor TinyASREngine: SpeechEngine {
    public let model: SpeechModel
    public let directory: URL
    private var models: TinyModels?
    private let languages = LanguageChoice()

    public init(model: SpeechModel, directory: URL) {
        self.model = model
        self.directory = directory
    }

    public var isReady: Bool { models != nil }

    /// Applies to the next pass and live session: the primary language, then the second one; [] = all of the model's.
    public nonisolated func setLanguages(_ codes: [String]) { languages.value = codes }

    public func load(progress: (@Sendable (Double) -> Void)?) async throws {
        if models != nil { return }
        let missing = ModelInstaller.missingFiles(of: model, in: directory)
        let total = Double(max(1, missing.reduce(0) { $0 + $1.compressedBytes }))
        var done = 0
        for file in missing {
            let base = done
            let data = try await FileDownloader.fetch(file.url) { written in
                progress?(min(1, Double(base + Int(written)) / total))
            }
            try ModelInstaller.install(data, as: file, into: directory)
            done += file.compressedBytes
        }
        progress?(1)

        guard let recognizer = model.files.first, let vad = model.files.last else { throw EngineError.notLoaded }
        let asrData = try Data(contentsOf: directory.appendingPathComponent(recognizer.name))
        let vadData = try Data(contentsOf: directory.appendingPathComponent(vad.name))
        var err = [CChar](repeating: 0, count: 512)
        let pointer: OpaquePointer? = asrData.withUnsafeBytes { asr in
            vadData.withUnsafeBytes { v in
                tinyasr_load(asr.bindMemory(to: UInt8.self).baseAddress, asr.count,
                             v.bindMemory(to: UInt8.self).baseAddress, v.count, &err, err.count)
            }
        }
        guard let pointer else {
            // A damaged file on disk: delete it so the next attempt downloads it again.
            for file in model.files { try? FileManager.default.removeItem(at: directory.appendingPathComponent(file.name)) }
            throw EngineError.load(String(cString: err))
        }
        tinyasr_set_threads(pointer, Self.performanceCores)
        models = TinyModels(pointer)
    }

    /// Full-context second pass (beam 4, the library default) over the audio (a piece of the dictation, or all of it):
    /// in the primary language, in the second one only when the primary heard (almost) no words (R61).
    public func transcribe(samples: [Float]) async throws -> String {
        try await recognize(samples: samples).text
    }

    /// With the words below `WordConfidence.threshold` (tinyasr's "conf", 0.8.5).
    public func recognize(samples: [Float]) async throws -> Recognition {
        guard let models else { throw EngineError.notLoaded }
        let codes = languages.value
        guard let primary = codes.first else { return Self.pass(models, samples, nil) }
        return try await PrimaryLanguage.recognize(
            seconds: Double(samples.count) / SpeechEngines.sampleRate, primary: primary, secondary: codes.dropFirst().first,
            text: \.text
        ) { Self.pass(models, samples, $0) }
    }

    /// One full-context pass; `langs` as tinyasr takes it (nil: all of the model's languages).
    private static func pass(_ models: TinyModels, _ samples: [Float], _ langs: String?) -> Recognition {
        TinyASRFileText.recognition(pieces(models, samples, langs))
    }

    /// The pass's pieces as tinyasr gives them (JSON arrays of words).
    static func pieces(_ models: TinyModels, _ samples: [Float], _ langs: String?) -> [String] {
        let file = samples.withUnsafeBufferPointer { pcm in
            withOptionalCString(langs) { tinyasr_file_new(models.pointer, pcm.baseAddress, pcm.count, $0, 0) }
        }
        defer { tinyasr_file_free(file) }
        var pieces: [String] = []
        while let piece = tinyasr_file_next(file) { pieces.append(String(cString: piece)) }
        return pieces
    }

    /// The words of one pass of `samples` with their confidences, as tinyasr gives them (`mynah-cli words`).
    public func pieces(samples: [Float]) throws -> [String] {
        guard let models else { throw EngineError.notLoaded }
        let codes = languages.value
        return Self.pieces(models, samples, codes.isEmpty ? nil : codes[0])
    }

    public func transcribe(file url: URL) async throws -> String {
        try await transcribe(samples: AudioFileReader.samples(url))
    }

    public func liveStarter() -> LiveStarter? {
        let languages = self.languages
        return models.map { models in
            { @Sendable onText in TinyLiveSession(models: models, languages: languages.value, onText: onText) }
        }
    }

    /// The library's advice for Apple: as many threads as performance cores.
    private static var performanceCores: UInt32 {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) != 0 || cores <= 0 {
            cores = Int32(ProcessInfo.processInfo.activeProcessorCount)
        }
        return UInt32(max(1, min(cores, 8)))
    }
}

/// tinyasr streaming for the live bar (greedy), in the primary language only (R61). All library calls run on one
/// serial queue.
final class TinyLiveSession: LivePreview, @unchecked Sendable {
    private let queue = DispatchQueue(label: "mynah.tinyasr.live", qos: .userInitiated)
    private let models: TinyModels
    private var session: OpaquePointer?  // queue only
    private var text = TinyASRLiveText()  // queue only
    private let onText: @Sendable (String) -> Void

    init(models: TinyModels, languages: [String], onText: @escaping @Sendable (String) -> Void) {
        self.models = models
        self.onText = onText
        let args = TinyASRLanguages.liveArguments(languages)
        session = withOptionalCString(args.langs) { langs in
            withOptionalCString(args.startLang) { start in tinyasr_session_new(models.pointer, langs, start, nil, 0, 0) }
        }
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData else { return }
        let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
        queue.async { [self] in
            guard let session else { return }
            let events = samples.withUnsafeBufferPointer { tinyasr_session_push(session, $0.baseAddress, $0.count) }
            guard let events else { return }
            let before = text.text
            text.apply(String(cString: events))
            if text.text != before { onText(text.text) }
        }
    }

    func stop() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if let session { tinyasr_session_free(session) }
                session = nil
                done.resume()
            }
        }
    }

    deinit {
        // stop() not called: every queued push retains self, so none can still be using the session.
        if let session { tinyasr_session_free(session) }
    }
}

/// `body` gets a C string for `string`, or NULL for nil.
private func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    guard let string else { return body(nil) }
    return string.withCString { body($0) }
}

/// URLSession download with byte progress. `fetch` returns small files (tinyasr: tens of MB) as Data;
/// `download` moves large ones (the polish model, R58) to a path without reading them into memory.
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Error>?
    private let onProgress: @Sendable (Int64) -> Void
    private let destination: URL
    private let lock = NSLock()

    private init(destination: URL, onProgress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    static func fetch(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> Data {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("mynah-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await download(url, to: temporary, progress: progress)
        return try Data(contentsOf: temporary)
    }

    /// Replaces whatever is at `destination` once the download is complete; nothing is written on failure or cancel.
    static func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let downloader = FileDownloader(destination: destination, onProgress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: downloader, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                downloader.lock.withLock { downloader.continuation = continuation }
                task.resume()
                if Task.isCancelled { task.cancel() }  // cancelled before the handler could see the task run
            }
        } onCancel: {
            task.cancel()  // didCompleteWithError then fails the continuation
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        let c = lock.withLock { () -> CheckedContinuation<Void, Error>? in
            defer { continuation = nil }
            return continuation
        }
        c?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite _: Int64) {
        onProgress(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(.failure(EngineError.download(http.statusCode)))
            return
        }
        // The temporary file is deleted when this method returns.
        finish(Result {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
