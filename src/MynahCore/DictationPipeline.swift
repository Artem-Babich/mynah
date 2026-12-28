// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Finds pauses in 16 kHz mono audio as it is recorded (R58, 0.7.4): a frame is speech when it is clearly louder
/// than the quietest frames of the last 3 s (the room's noise floor, at most −46 dBFS). A pause of `minPause` after
/// at least `minSpeech` of speech splits the recording in the middle of the pause's first `minPause`. A shorter
/// pause (`shortPause`, after at least 0.5 s of speech) is only noted: the text so far can be recognized ahead.
/// Once the open piece is `longPiece` long, a pause of `longPiecePause` splits too, so little is left for the stop.
public struct PauseSegmenter: Sendable {
    public static let frame = 320  // 20 ms
    public var minPause = 9_600  // 0.6 s
    public var minSpeech = 16_000  // 1 s
    public var shortPause = 3_200  // 0.2 s
    public var longPiece = 128_000  // 8 s
    public var longPiecePause = 4_800  // 0.3 s
    /// Sample index right after the last speech frame; nil until speech was heard.
    public private(set) var speechEnd: Int?
    /// Where the latest short pause was noticed, and how many were noticed so far.
    public private(set) var lastShortPause = 0
    public private(set) var shortPauses = 0

    private var partial: [Float] = []
    private var position = 0  // samples already framed
    private var recent: [Float] = []  // RMS of the last 150 frames (3 s)
    private var recentIndex = 0
    private var silentFrames = 0
    private var speechSinceCut = 0
    private var speechSinceShortPause = 0
    private var lastCut = 0

    public init() {}

    /// Feeds the next samples; returns the split points found in them (absolute sample indices).
    public mutating func feed(_ samples: ArraySlice<Float>) -> [Int] {
        var cuts: [Int] = []
        partial.append(contentsOf: samples)
        var offset = 0
        while partial.count - offset >= Self.frame {
            let frame = partial[offset..<offset + Self.frame]
            offset += Self.frame
            if let cut = add(frame) { cuts.append(cut) }
        }
        partial.removeFirst(offset)
        return cuts
    }

    private mutating func add(_ frame: ArraySlice<Float>) -> Int? {
        let rms = (frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(frame.count)).squareRoot()
        if recent.count < 150 { recent.append(rms) } else { recent[recentIndex] = rms; recentIndex = (recentIndex + 1) % 150 }
        // Capped, so speech from the first frame (no quiet frame yet) still counts as speech.
        let floor = min(max(recent.min() ?? rms, 0.0003), 0.005)
        position += Self.frame
        if rms > max(floor * 3.2, 0.0015) {
            speechEnd = position
            silentFrames = 0
            speechSinceCut += Self.frame
            speechSinceShortPause += Self.frame
            return nil
        }
        silentFrames += 1
        if silentFrames * Self.frame >= shortPause, speechSinceShortPause >= 8_000 {
            speechSinceShortPause = 0
            lastShortPause = position
            shortPauses += 1
        }
        let pause = position - lastCut >= longPiece ? longPiecePause : minPause
        guard let end = speechEnd, speechSinceCut >= minSpeech, silentFrames * Self.frame >= pause else { return nil }
        speechSinceCut = 0
        lastCut = end + pause / 2
        return lastCut
    }
}

/// One dictation, recognized and polished in pieces while it is recorded (R58, 0.7.4), so that at stop only the
/// speech after the last pause is left:
/// - a pause (`PauseSegmenter`) closes a piece; pieces are recognized in order;
/// - recognized text is polished sentence by sentence, in order; an unfinished sentence waits for the next piece;
/// - at a short pause the open piece is recognized ahead and its sentences but the last one are polished ahead, so
///   when the same sentence comes out of the piece's own recognition, its polished text is ready;
/// - at stop only the rest after the last piece is recognized, always (0.8.1: quiet last words the pause detector did
///   not hear are not lost); silence after speech it heard there is cut off, 3 s after that speech. A last sentence
///   the rest goes on with is polished again together with the rest.
/// If a piece fails to be recognized, `finish` recognizes the whole recording in one pass, as before 0.7.4.
@MainActor
public final class DictationPipeline {
    public struct Result: Sendable {
        public var text: String
        /// The recognized text before polish (after the cleanup and the Dictionary).
        public var recognized: String
        /// `.polished` when any part was polished.
        public var outcome: PolishOutcome
        /// Characters of the pasted text polished while recording / after stop.
        public var reusedChars: Int
        public var newChars: Int
        /// Seconds of silence cut off the end; seconds spent recognizing after stop (the rest, or the fallback).
        public var trimmed: Double
        public var sttSeconds: Double
        /// Seconds from the end of recognition to the polished text (waiting for sentences still being polished, then
        /// the new ones).
        public var polishSeconds: Double
        public var piecesBeforeStop: Int
        public var fallback: Bool
        /// Of `sttSeconds` / `polishSeconds`: waiting for work started before stop.
        public var sttWait: Double
        public var polishWait: Double
        /// Seconds of audio after the last piece recognized at stop, and the words recognized in it (0.8.1).
        public var tailSeconds: Double = 0
        public var tailWords = 0
    }

    public typealias Transcribe = @Sendable ([Float]) async throws -> String
    public typealias Polish = @Sendable (String) async -> (text: String, outcome: PolishOutcome)

    private struct Unit {
        let recognized: String
        let text: String
        let outcome: PolishOutcome
        let beforeStop: Bool
    }

    /// Unfinished text is polished anyway once it is this long (e.g. a model that writes no punctuation).
    static let maxPendingChars = 150
    private static let tailMargin = 48_000  // 3 s kept after the last speech heard after the last piece (was 0.3 s)
    private static let minTail = 4_800  // a rest after the last piece shorter than 0.3 s holds no words
    private static let unheardPiece = 160_000  // 10 s
    private static let lookAheadSpacing = 24_000  // at most one look-ahead per 1.5 s of audio

    private let transcribe: Transcribe
    private let prepare: (String) -> String?
    private let polish: Polish
    private var segmenter = PauseSegmenter()
    private var fed = 0
    private var buffer: [Float] = []
    private var lastCut = 0
    private var shortPausesSeen = 0
    private var lastLookAhead = -lookAheadSpacing
    private var pieces = 0
    private var pending = ""
    private var units: [Unit] = []
    /// Polished ahead, by the sentence's words (only results that may be pasted: polished or kept by the guard).
    private var ahead: [String: (text: String, outcome: PolishOutcome)] = [:]
    private var aheadQueued: Set<String> = []
    private var failed = false
    private var stopped = false
    private var sttChain: Task<Void, Never>?
    private var polishChain: Task<Void, Never>?

    /// Every word recognized in closed pieces, in order (the live bar shows the stream's words after these).
    public private(set) var recognizedWords: [String] = []
    /// After each piece: the text recognized and polished so far (polished sentences, then recognized text still
    /// waiting) and the number of recognized words.
    public var onProgress: ((String, Int) -> Void)?

    /// `prepare`: the cleanup and the Dictionary (nil = nothing to paste). `polish`: the polish step with its guard and
    /// time limit; returns the text with `.off` / `.notReady` while polish cannot run.
    public init(transcribe: @escaping Transcribe, prepare: @escaping (String) -> String?, polish: @escaping Polish) {
        self.transcribe = transcribe
        self.prepare = prepare
        self.polish = polish
    }

    /// The recorder's next samples (16 kHz mono).
    public func append(_ chunk: [Float]) {
        guard !stopped else { return }
        buffer.append(contentsOf: chunk)
        fed += chunk.count
        let cuts = segmenter.feed(chunk[...])
        for cut in cuts {
            enqueuePiece(lastCut..<cut)
            lastCut = cut
        }
        // 10 s after the last piece with nothing heard (silence, or speech too quiet for the pause detector) are
        // recognized now, so the rest left for the stop stays short however long the pause (0.8.1).
        // shortcut: a quiet word that runs over this cut is split in two; fine while quiet speech that long is rare.
        if let speechEnd = segmenter.speechEnd, speechEnd <= lastCut, fed - lastCut >= Self.unheardPiece {
            enqueuePiece(lastCut..<fed)
            lastCut = fed
        }
        if segmenter.shortPauses != shortPausesSeen {
            shortPausesSeen = segmenter.shortPauses
            let at = segmenter.lastShortPause
            if cuts.isEmpty, at > lastCut, at - lastLookAhead >= Self.lookAheadSpacing {
                lastLookAhead = at
                enqueueLookAhead(lastCut..<at)
            }
        }
    }

    /// Waits for the pieces recognized and polished so far (tests, CLI).
    public func idle() async {
        await sttChain?.value
        await polishChain?.value
    }

    /// Waits for the pieces and look-aheads recognized so far, not for polish (tests).
    func recognitionIdle() async {
        await sttChain?.value
    }

    /// The recording was cancelled: nothing more is recognized or polished.
    public func cancel() {
        stopped = true
        sttChain?.cancel()
        polishChain?.cancel()
    }

    /// Recording stopped; `all` is every sample recorded. Recognizes and polishes what is left and returns the text.
    /// Throws only when the one-pass fallback fails to recognize the recording.
    public func finish(_ all: [Float]) async throws -> Result {
        if all.count > fed { append(Array(all[fed...])) }
        stopped = true
        let speechEnd = segmenter.speechEnd
        // The pause detector may not hear quiet last words (0.8.1), so the rest after the last piece is recognized
        // whatever it heard: only the silence after speech it heard there is cut, 3 s after it (quiet words may follow).
        let heardAfterCut = speechEnd.map { $0 > lastCut } ?? false
        let end = heardAfterCut ? min(all.count, (speechEnd ?? 0) + Self.tailMargin) : all.count
        let trimmed = Double(all.count - end) / 16_000
        let t0 = Date()
        await sttChain?.value
        let sttWait = Date().timeIntervalSince(t0)
        var fallback = failed || speechEnd == nil
        let carried = pending  // unfinished text of the last piece: joined with the rest below
        var tailSeconds = 0.0
        var tailWords = 0
        if !fallback, heardAfterCut || end - lastCut >= Self.minTail {
            do {
                let raw = try await transcribe(Self.padded(all[lastCut..<end]))
                let words = recognizedWords.count
                recognized(raw, flushNow: false)  // nothing on silence
                tailSeconds = Double(end - lastCut) / 16_000
                tailWords = recognizedWords.count - words
            } catch { fallback = true }
        }
        if fallback {
            // As before 0.7.4: the whole recording in one pass.
            await polishChain?.value
            units = []
            pending = ""
            recognized(try await transcribe(all), flushNow: false)
        }
        let sttSeconds = Date().timeIntervalSince(t0)
        let t1 = Date()
        await polishChain?.value
        let polishWait = Date().timeIntervalSince(t1)
        // The last sentence polished while recording goes on in the words after it: polished again as a whole.
        if !fallback, carried.isEmpty, tailWords > 0, let last = units.last, Self.continues(last.recognized, with: pending) {
            units.removeLast()
            // Not reused from polish ahead: the sentence and the first one after it go to the model together.
            for sentence in Self.sentences(last.recognized) + Self.sentences(pending).prefix(1) {
                aheadQueued.remove(Self.key(sentence))
            }
            pending = last.recognized + " " + pending
        }
        flush(all: true)
        await polishChain?.value
        return Result(
            text: units.map(\.text).joined(separator: " "),
            recognized: units.map(\.recognized).joined(separator: " "),
            outcome: units.contains { $0.outcome == .polished } ? .polished : units.first?.outcome ?? .off,
            reusedChars: units.filter(\.beforeStop).reduce(0) { $0 + $1.text.count },
            newChars: units.filter { !$0.beforeStop }.reduce(0) { $0 + $1.text.count },
            trimmed: trimmed, sttSeconds: sttSeconds, polishSeconds: Date().timeIntervalSince(t1), piecesBeforeStop: pieces,
            fallback: fallback, sttWait: sttWait, polishWait: polishWait, tailSeconds: tailSeconds, tailWords: tailWords)
    }

    /// `next` (the words after the last piece) goes on with the sentence `previous`: it is unfinished (polished anyway
    /// past 150 characters), trailed off (…) or `next` starts in lower case.
    nonisolated static func continues(_ previous: String, with next: String) -> Bool {
        let trimmed = previous.trimmingCharacters(in: .whitespaces)
        return !endsSentence(trimmed) || trimmed.hasSuffix("...") || trimmed.hasSuffix("…")
            || next.first(where: \.isLetter)?.isLowercase == true
    }

    // MARK: recognition

    /// At least 1 s (Parakeet refuses shorter audio): silence is added after a short rest.
    static func padded(_ audio: ArraySlice<Float>) -> [Float] {
        Array(audio) + [Float](repeating: 0, count: max(0, 16_000 - audio.count))
    }

    private func enqueuePiece(_ range: Range<Int>) {
        let audio = Self.padded(buffer[range])
        let previous = sttChain
        let transcribe = transcribe
        sttChain = Task { [weak self] in
            await previous?.value
            guard let self, !self.failed, !Task.isCancelled else { return }
            do {
                let raw = try await transcribe(audio)
                self.pieces += 1
                self.recognized(raw)
                self.progress()
            } catch {
                self.failed = true
            }
        }
    }

    /// The open piece so far, recognized ahead: its sentences but the last are polished ahead. A failure changes nothing.
    private func enqueueLookAhead(_ range: Range<Int>) {
        let audio = Self.padded(buffer[range])
        let previous = sttChain
        let transcribe = transcribe
        sttChain = Task { [weak self] in
            await previous?.value
            guard let self, !self.failed, !self.stopped, !Task.isCancelled,
                  let raw = try? await transcribe(audio), let text = self.prepare(raw),
                  self.pending.isEmpty  // its first sentence would be joined to unfinished text
            else { return }
            // Not the last sentence: it may be unfinished (the recognizer ends any audio with a full stop).
            for sentence in Self.sentences(text).dropLast() where Self.endsSentence(sentence) { self.polishAhead(sentence) }
        }
    }

    /// `flushNow`: false at stop, where `finish` flushes everything at once.
    private func recognized(_ raw: String, flushNow: Bool = true) {
        guard let text = prepare(raw) else { return }
        recognizedWords += PolishGuard.words(text).map(\.word)
        pending = pending.isEmpty ? text : pending + " " + text
        if flushNow { flush(all: false) }
    }

    // MARK: polish

    /// Sends finished sentences (all of `pending` when `all`, or when it grew too long) to polish, in order. At stop
    /// (`all`) neighbouring sentences not polished ahead go to the model together: one call costs less than several.
    private func flush(all: Bool) {
        var sentences = Self.sentences(pending)
        pending = ""
        if !all, let last = sentences.last, !Self.endsSentence(last) {
            let unfinished = sentences.removeLast()
            if unfinished.count < Self.maxPendingChars { pending = unfinished } else { sentences.append(unfinished) }
        }
        guard all else {
            for sentence in sentences { polishInOrder(sentence) }
            return
        }
        var group: [String] = []
        for sentence in sentences {
            if aheadQueued.contains(Self.key(sentence)) {  // polished ahead, or queued before it in the chain
                if !group.isEmpty { polishInOrder(group.joined(separator: " ")) }
                group = []
                polishInOrder(sentence)
            } else {
                group.append(sentence)
            }
        }
        if !group.isEmpty { polishInOrder(group.joined(separator: " ")) }
    }

    private func polishInOrder(_ sentence: String) {
        let previous = polishChain
        let polish = polish
        let key = Self.key(sentence)
        polishChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if let ready = self.ahead[key] {
                self.units.append(Unit(recognized: sentence, text: ready.text, outcome: ready.outcome, beforeStop: true))
            } else {
                let result = await polish(sentence)
                self.units.append(Unit(recognized: sentence, text: result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                                       outcome: result.outcome, beforeStop: !self.stopped))
            }
            if !self.stopped { self.progress() }
        }
    }

    private func polishAhead(_ sentence: String) {
        let key = Self.key(sentence)
        guard ahead[key] == nil, !aheadQueued.contains(key) else { return }
        aheadQueued.insert(key)
        let previous = polishChain
        let polish = polish
        polishChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            // Not started by the stop: `finish` polishes it together with its neighbours in one call.
            guard !self.stopped else {
                self.aheadQueued.remove(key)
                return
            }
            let result = await polish(sentence)
            if result.outcome == .polished || result.outcome == .rejected {
                self.ahead[key] = (result.text.trimmingCharacters(in: .whitespacesAndNewlines), result.outcome)
            }
        }
    }

    private func progress() {
        let shown = (units.map(\.text) + [pending]).filter { !$0.isEmpty }.joined(separator: " ")
        onProgress?(shown, recognizedWords.count)
    }

    static func key(_ sentence: String) -> String { PolishGuard.words(sentence).map(\.word).joined(separator: " ") }

    nonisolated static func endsSentence(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        while let last = trimmed.last, "»\")”".contains(last) { trimmed.removeLast() }
        guard let last = trimmed.last else { return false }
        return ".?!…".contains(last)
    }

    /// Splits after . ? ! … (and a closing quote or bracket after them) followed by a space.
    nonisolated static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            current.append(c)
            let next = i + 1 < chars.count ? chars[i + 1] : " "
            if next.isWhitespace, endsSentence(current) {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { result.append(rest) }
        return result
    }
}

extension LiveTranscript {
    /// The live stream's words after `words` (the words already recognized in pieces). The stream may have heard a
    /// word more or less than the pieces, so the cut is put after the last two recognized words where they appear
    /// near the expected place.
    public static func tail(afterWords words: [String], in stream: String) -> String {
        let heard = PolishGuard.words(stream)
        guard !words.isEmpty else { return stream }
        let expected = words.count
        let lastTwo = words.suffix(2).map { $0.lowercased() }
        var cut = expected
        for delta in [0, 1, -1, 2, -2, 3, -3, 4, -4] {
            let k = expected + delta
            guard k >= lastTwo.count, k <= heard.count else { continue }
            if heard[(k - lastTwo.count)..<k].map({ $0.word }) == lastTwo { cut = k; break }
        }
        guard cut < heard.count else { return "" }
        return String(stream[heard[cut].range.lowerBound...])
    }
}
