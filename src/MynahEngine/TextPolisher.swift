// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MynahCore
#if arch(arm64)
import CLlama
#endif

public enum PolishError: Error, LocalizedError {
    case unsupported, load(String), tooLong, outputLimit, decode(Int32)
    public var errorDescription: String? {
        switch self {
        case .unsupported: return L.t(.polishUnsupported)
        case .load(let reason): return reason
        case .tooLong: return "text too long"
        case .outputLimit: return "answer too long"
        case .decode(let code): return "decode \(code)"
        }
    }
}

/// Light correction of the final text by a local model (R58): Qwen3 4B Instruct, llama.cpp, Metal.
/// The instructions + examples (`PolishPrompt.prefix(for:)`) are evaluated once and kept in the KV cache, so a
/// dictation costs only its own tokens; a changed instruction re-evaluates only the tokens after the common part. Apple Silicon only (`PolishSupport`).
public actor TextPolisher {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public var isInstalled: Bool { ModelInstaller.isInstalled(PolishModel.file, in: directory) }

    #if arch(arm64)
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    /// The prompt prefix now in the KV cache (positions 0..<count).
    private var cached: [llama_token] = []
    private var cachedText = ""
    /// The latest answers, newest first: guesses for an answer that writes a sentence again (`DraftLookup`).
    private var recentAnswers: [[llama_token]] = []
    private static let recentAnswerCount = 4
    /// Tokens guessed per step: a step of 9 tokens costs about as much as one on the GPU.
    private static let draftTokens = 8
    private static let contextTokens: UInt32 = 2048
    private static let batchTokens: UInt32 = 1024
    private static let warmStep = 32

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
            try usePrefix(PolishPrompt.prefix)
        } catch {
            unload()
            throw error
        }
    }

    public func unload() {
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        (sampler, context, model, cached, cachedText, recentAnswers) = (nil, nil, nil, [], "", [])
    }

    /// Puts `prefix` into the KV cache, keeping the tokens it shares with the cached one (the frame before the
    /// instruction). The instruction is sanitized (`PolishStyle`), so tokenizing it with special tokens is safe.
    private func usePrefix(_ prefix: String, cancellable: Bool = false) throws {
        guard let context, prefix != cachedText || cached.isEmpty else { return }
        cachedText = ""
        let tokens = tokenize(prefix, special: true)
        var common = 0
        while common < min(tokens.count, cached.count), tokens[common] == cached[common] { common += 1 }
        llama_memory_seq_rm(llama_get_memory(context), 0, Int32(common), -1)
        cached = Array(cached.prefix(common))
        if cancellable {
            // R60: in small steps, so a stop right after the start cancels it within ~0.05 s and the polish that
            // follows does not wait; the tokens evaluated so far stay usable.
            var done = common
            while done < tokens.count {
                try Task.checkCancellation()
                let end = min(tokens.count, done + Self.warmStep)
                try decode(Array(tokens[done..<end]), at: Int32(done))
                llama_synchronize(context)
                done = end
                cached = Array(tokens[..<done])
            }
        } else {
            try decode(Array(tokens[common...]), at: Int32(common))
        }
        llama_synchronize(context)
        cached = tokens
        cachedText = prefix
    }

    /// Evaluates the prompt of `style` ahead of the first dictation (after the instruction was changed), or with the
    /// earlier text in the window (`context`, R60) when a recording starts, so its passes find it in the cache.
    public func warm(_ style: PolishStyle, context: String = "") throws {
        guard self.context != nil else { return }
        try usePrefix(PolishPrompt.prefix(for: style, context: context), cancellable: !context.isEmpty)
    }

    /// The model's correction of `text` in `style`, or nil when the model is not loaded. Stops early when the task
    /// is cancelled (the polish time limit, `PolishStep`). An answer longer than `PolishPrompt.maxOutputTokens` is
    /// not used (`.outputLimit`: the dictation is pasted as recognized). `context`: the earlier text in the window (R60);
    /// `dictation`: this dictation's text polished so far (0.8.3). When the text would not fit with them, the
    /// dictation's text is left out first, then the window's.
    public func polish(_ text: String, style: PolishStyle = .default, context earlier: String = "",
                       dictation: String = "") throws -> String? {
        guard let context, let model, let sampler else { return nil }
        let vocab = llama_model_get_vocab(model)
        let parts = PolishPrompt.parts(text, style: style, context: earlier, dictation: dictation)
        let transcript = tokenize(parts.transcript, special: false)
        let input = tokenize(parts.open, special: true) + transcript + tokenize(parts.close, special: true)
        let maxOutput = Int32(PolishPrompt.maxOutputTokens(transcriptTokens: transcript.count,
                                                           allowStyleChanges: style.allowStyleChanges))
        try usePrefix(parts.prefix)
        let prefixTokens = Int32(cached.count)
        guard prefixTokens + Int32(input.count) + maxOutput <= Int32(Self.contextTokens) else {
            if !dictation.isEmpty { return try polish(text, style: style, context: earlier) }
            if !earlier.isEmpty { return try polish(text, style: style, context: "") }
            throw PolishError.tooLong
        }

        let memory = llama_get_memory(context)
        llama_memory_seq_rm(memory, 0, prefixTokens, -1)  // keep only the shared prefix
        llama_sampler_reset(sampler)
        try decode(input, at: prefixTokens)
        var position = prefixTokens + Int32(input.count)
        // Prompt lookup (0.8.3, `DraftLookup`): the tokens the answer probably goes on with, guessed from the
        // transcript and the recent answers, are evaluated with the last token in one step; the model's own (greedy)
        // pick after each is kept while it agrees with the guess, so the answer is the model's, written faster.
        let sources = [transcript] + recentAnswers
        var output: [llama_token] = []
        var next = llama_sampler_sample(sampler, context, -1)
        while true {
            try Task.checkCancellation()
            if llama_vocab_is_eog(vocab, next) {
                recentAnswers = Array(([output] + recentAnswers).prefix(Self.recentAnswerCount))
                return String(decoding: output.flatMap { piece($0, vocab) }, as: UTF8.self)
            }
            output.append(next)
            guard output.count < maxOutput else { throw PolishError.outputLimit }
            let draft = DraftLookup.draft(after: output, in: sources,
                                          limit: min(Self.draftTokens, Int(maxOutput) - 1 - output.count))
            try decode([next] + draft, at: position, allLogits: true)
            var agreed = 0
            next = llama_sampler_sample(sampler, context, 0)
            while agreed < draft.count, next == draft[agreed] {
                output.append(next)
                agreed += 1
                next = llama_sampler_sample(sampler, context, Int32(agreed))
            }
            position += Int32(1 + agreed)
            if agreed < draft.count { llama_memory_seq_rm(memory, 0, position, -1) }  // the guesses it did not agree with
        }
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

    /// Evaluates `tokens` at consecutive positions from `start`, in batches; logits only for the last one, or for every
    /// one (`allLogits`: a guess being checked, at most one batch).
    private func decode(_ tokens: [llama_token], at start: Int32, allLogits: Bool = false) throws {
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
                if allLogits { llama_batch_ext_set_output_logits(batch, index, true) }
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
    public func warm(_ style: PolishStyle, context: String = "") throws {}
    public func polish(_ text: String, style: PolishStyle = .default, context: String = "",
                       dictation: String = "") throws -> String? { nil }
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
