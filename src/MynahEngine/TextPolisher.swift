// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MynahCore
#if arch(arm64)
import CLlama
#endif

public enum PolishError: Error, LocalizedError {
    case unsupported, load(String), tooLong, decode(Int32)
    public var errorDescription: String? {
        switch self {
        case .unsupported: return L.t(.polishUnsupported)
        case .load(let reason): return reason
        case .tooLong: return "text too long"
        case .decode(let code): return "decode \(code)"
        }
    }
}

/// Light correction of the final text by a local model (R58): Qwen3 4B Instruct, llama.cpp, Metal.
/// The fixed instructions + examples (`PolishPrompt.prefix`) are evaluated once at load and kept in the
/// KV cache, so a dictation costs only its own tokens. Apple Silicon only (`PolishSupport`).
public actor TextPolisher {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public var isInstalled: Bool { ModelInstaller.isInstalled(PolishModel.file, in: directory) }

    #if arch(arm64)
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    private var prefixTokens: Int32 = 0
    private static let contextTokens: UInt32 = 2048
    private static let batchTokens: UInt32 = 1024

    public var isReady: Bool { context != nil }

    deinit {
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }

    /// Downloads the model if it is missing (progress 0…1, cancellable), then loads it.
    public func prepare(progress: (@Sendable (Double) -> Void)?) async throws {
        if context != nil { return }
        let file = PolishModel.file
        if !isInstalled {
            let staging = directory.appendingPathComponent(file.name + ".download")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let percent = PercentGate()
            do {
                try await FileDownloader.download(file.url, to: staging) { written in
                    let p = min(1, Double(written) / Double(file.compressedBytes))
                    if percent.changed(p) { progress?(p) }  // URLSession reports every few KB
                }
                try Task.checkCancellation()
            } catch {
                try? FileManager.default.removeItem(at: staging)  // nothing half-downloaded is kept
                throw error
            }
            try ModelInstaller.installFile(at: staging, as: file, into: directory)  // deletes the staging file
        }
        progress?(1)
        try Task.checkCancellation()
        try load(directory.appendingPathComponent(file.name).path)
    }

    private func load(_ path: String) throws {
        Self.backend
        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = 999
        // The file passed its checksum when installed; a failure here is memory or GPU, so it is kept.
        guard let model = llama_model_load_from_file(path, modelParams) else {
            throw PolishError.load("cannot load \(PolishModel.file.name)")
        }
        var contextParams = llama_context_default_params()
        contextParams.n_ctx = Self.contextTokens
        contextParams.n_batch = Self.batchTokens
        contextParams.no_perf = true
        guard let context = llama_init_from_model(model, contextParams) else {
            llama_model_free(model)
            throw PolishError.load("cannot create llama context")
        }
        self.model = model
        self.context = context
        sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        do {
            let prefix = tokenize(PolishPrompt.prefix, special: true)
            try decode(prefix, at: 0)
            prefixTokens = Int32(prefix.count)
        } catch {
            unload()
            throw error
        }
    }

    public func unload() {
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        (sampler, context, model, prefixTokens) = (nil, nil, nil, 0)
    }

    /// The model's correction of `text`, or nil when the model is not loaded. Stops early when the task is
    /// cancelled (the polish time limit, `PolishStep`).
    public func polish(_ text: String) throws -> String? {
        guard let context, let model, let sampler else { return nil }
        let vocab = llama_model_get_vocab(model)
        let parts = PolishPrompt.parts(text)
        let input = tokenize(parts.open, special: true) + tokenize(parts.transcript, special: false)
            + tokenize(parts.close, special: true)
        let maxOutput = Int32(input.count) * 2 + 32
        guard prefixTokens + Int32(input.count) + maxOutput <= Int32(Self.contextTokens) else { throw PolishError.tooLong }

        llama_memory_seq_rm(llama_get_memory(context), 0, prefixTokens, -1)  // keep only the shared prefix
        llama_sampler_reset(sampler)
        try decode(input, at: prefixTokens)
        var position = prefixTokens + Int32(input.count)
        var bytes: [UInt8] = []
        for _ in 0..<maxOutput {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            bytes += piece(token, vocab)
            try decode([token], at: position)
            position += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func tokenize(_ text: String, special: Bool) -> [llama_token] {
        guard let model, !text.isEmpty else { return [] }
        let vocab = llama_model_get_vocab(model)
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        var n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), false, special)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), false, special)
        }
        return Array(tokens.prefix(Int(max(0, n))))
    }

    private func piece(_ token: llama_token, _ vocab: OpaquePointer?) -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        if n < 0 {
            buffer = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, false)
        }
        return buffer.prefix(Int(max(0, n))).map { UInt8(bitPattern: $0) }
    }

    /// Evaluates `tokens` at consecutive positions from `start`, in batches; logits only for the last one.
    private func decode(_ tokens: [llama_token], at start: Int32) throws {
        guard let context, !tokens.isEmpty else { return }
        let batch = llama_batch_ext_init(context)
        defer { llama_batch_ext_free(batch) }
        var offset = 0
        while offset < tokens.count {
            let end = min(tokens.count, offset + Int(Self.batchTokens))
            llama_batch_ext_clear(batch)
            for i in offset..<end {
                let index = llama_batch_ext_add_token(batch, 0, tokens[i])
                var pos = start + Int32(i)
                llama_batch_ext_set_pos(batch, index, &pos)
            }
            llama_batch_ext_set_output_logits(batch, Int32(end - offset - 1), end == tokens.count)
            let code = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
            guard code == 0 else { throw PolishError.decode(code) }
            offset = end
        }
    }

    /// Once per process: quiet llama.cpp's stderr logging.
    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()
    #else
    public var isReady: Bool { false }
    public func prepare(progress: (@Sendable (Double) -> Void)?) async throws { throw PolishError.unsupported }
    public func unload() {}
    public func polish(_ text: String) throws -> String? { nil }
    #endif
}

/// Lets progress through only when the whole percent changes.
private final class PercentGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1
    func changed(_ fraction: Double) -> Bool {
        let percent = Int(fraction * 100)
        return lock.withLock {
            guard percent != last else { return false }
            last = percent
            return true
        }
    }
}
