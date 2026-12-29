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
/// - (0.8.3, rolling polish) every sentence is polished with this dictation's text polished so far as context;
///   «...» where the recognizer paused is not the end of a sentence (`joinPauses`): a piece that ends so waits for the
///   next one (polished ahead for a stop right after it); a sentence that probably goes on with the one before it
///   (`continues`) is polished together with it, and the result replaces that sentence, in the pasted text and in the
///   live bar;
/// - at a short pause the open piece is recognized ahead and its sentences but the last one are polished ahead, so
///   when the same sentence comes out of the piece's own recognition, its polished text is ready;
/// - at stop only the rest after the last piece is recognized, always (0.8.1: quiet last words the pause detector did
///   not hear are not lost); silence after speech it heard there is cut off, 3 s after that speech. A last sentence
///   the rest goes on with is polished again together with the rest (the same joining as while recording).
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
        /// For the log (0.8.6), so a lost phrase can be traced: pieces closed but not recognized yet when the stop came,
        /// whether a look-ahead was being recognized then, the audio the recorder had not handed over yet (s), each
        /// piece, and whether the pause detector heard speech in the rest.
        public var inFlightAtStop = 0
        public var lookAheadAtStop = false
        public var unfedAtStop: Double = 0
        public var pieceReports: [PieceReport] = []
        public var tailHeard = false

        /// One log line without the text: each piece, what was in flight at the stop, the rest; a warning when the live
        /// bar heard words after the pieces (`liveWordsAfterPieces`) and the rest gave none.
        public func diagnostics(liveWordsAfterPieces: Int) -> String {
            let pieces = pieceReports.map {
                String(format: "%.1f+%.1fs %d words %.2fs%@", $0.start, $0.seconds, $0.words, $0.recognition,
                       $0.beforeStop ? "" : " (after stop)")
            }
            var line = "pieces: " + (pieces.isEmpty ? "none" : pieces.joined(separator: ", "))
                + String(format: "; in flight at stop: %d pieces, look-ahead %@, audio not handed over %.2fs",
                         inFlightAtStop, lookAheadAtStop ? "yes" : "no", unfedAtStop)
                + String(format: "; rest %.1fs %@, %d words", tailSeconds, tailHeard ? "heard speech" : "no speech heard",
                         tailWords)
                + "; live bar after the pieces: \(liveWordsAfterPieces) words"
            if !fallback, tailWords == 0, liveWordsAfterPieces > 0 {
                line += "; ⚠️ the live bar heard \(liveWordsAfterPieces) words after the pieces, the rest gave 0"
            }
            return line
        }
    }

    /// A piece recognized (0.8.6, for the log): where it starts and how long it is (s), the words it gave, the seconds
    /// its recognition took, and whether it was recognized before the stop.
    public struct PieceReport: Sendable, Equatable {
        public var start: Double
        public var seconds: Double
        public var words: Int
        public var recognition: Double
        public var beforeStop: Bool
    }

    public typealias Transcribe = @Sendable ([Float]) async throws -> String
    public typealias Polish = @Sendable (String) async -> (text: String, outcome: PolishOutcome)
    /// The text to polish and this dictation's text polished before it (0.8.3, `dictationContext`), for the model's
    /// prompt and the guard.
    public typealias ContextualPolish = @Sendable (String, String) async -> (text: String, outcome: PolishOutcome)
    /// Recognition with the words the recognizer was unsure of (0.8.5, `WordConfidence`).
    public typealias Recognize = @Sendable ([Float]) async throws -> Recognition
    /// `ContextualPolish` that also gets the words this dictation was heard unsure of (0.8.5), to mark for the model.
    public typealias MarkedPolish = @Sendable (String, String, Set<String>) async -> (text: String, outcome: PolishOutcome)

    private struct Unit {
        let recognized: String
        let text: String
        let outcome: PolishOutcome
        let beforeStop: Bool
    }

    /// Unfinished text is polished anyway once it is this long (e.g. a model that writes no punctuation).
    static let maxPendingChars = 150
    /// A sentence is polished together with the one before it only while both are at most this long (0.8.3), so a run
    /// of joined fragments cannot grow into a long text polished again and again.
    static let maxJoinedChars = 300
    /// This dictation's polished text the model gets as context: at most this long (0.8.3).
    static let maxContextChars = 600
    /// The model writes again at most this much text it had polished before (0.8.3): a stop may come any moment and the
    /// paste would wait for it. Words that go on with a longer sentence are polished alone and joined to it as text
    /// (`stitched`).
    static let maxRepolish = 100
    /// A sentence of at most this many words probably goes on with the one before it («…рассказ. И отправлю.»).
    nonisolated static let maxShortWords = 3
    private static let tailMargin = 48_000  // 3 s kept after the last speech heard after the last piece (was 0.3 s)
    private static let minTail = 4_800  // a rest after the last piece shorter than 0.3 s holds no words
    private static let unheardPiece = 160_000  // 10 s
    private static let lookAheadSpacing = 24_000  // at most one look-ahead per 1.5 s of audio

    private let recognize: Recognize
    private let prepare: (String) -> String?
    private let polish: MarkedPolish
    /// The words recognized unsure in this dictation so far (0.8.5); polish marks them wherever they appear.
    private var uncertain: Set<String> = []
    private var segmenter = PauseSegmenter()
    private var fed = 0
    private var buffer: [Float] = []
    private var lastCut = 0
    private var shortPausesSeen = 0
    private var lastLookAhead = -lookAheadSpacing
    private var pieces = 0
    /// Pieces closed so far, look-aheads not done yet, and each piece recognized (0.8.6, for the log).
    private var piecesClosed = 0
    private var lookAheads = 0
    private var pieceReports: [PieceReport] = []
    private var pending = ""
    private var units: [Unit] = []
    /// The first unit of the context of this dictation (`dictationContext`).
    private var contextStart = 0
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
    public convenience init(transcribe: @escaping Transcribe, prepare: @escaping (String) -> String?,
                            polish: @escaping Polish) {
        self.init(transcribe: transcribe, prepare: prepare, contextualPolish: { text, _ in await polish(text) })
    }

    /// `contextualPolish` also gets this dictation's text polished before the text (0.8.3).
    public convenience init(transcribe: @escaping Transcribe, prepare: @escaping (String) -> String?,
                            contextualPolish: @escaping ContextualPolish) {
        self.init(recognize: { Recognition(text: try await transcribe($0)) }, prepare: prepare,
                  markedPolish: { text, dictation, _ in await contextualPolish(text, dictation) })
    }

    /// `recognize` also gives the words heard unsure, which `markedPolish` gets (0.8.5).
    public init(recognize: @escaping Recognize, prepare: @escaping (String) -> String?,
                markedPolish: @escaping MarkedPolish) {
        self.recognize = recognize
        self.prepare = prepare
        self.polish = markedPolish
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

    /// The live stream's words after the words of the pieces (not the `restWords` of the rest at stop), for the log
    /// (0.8.6): the live bar heard them; the pieces or the rest should have given them.
    public func liveWordsAfterPieces(in stream: String, restWords: Int) -> Int {
        PolishGuard.words(LiveTranscript.tail(afterWords: Array(recognizedWords.dropLast(restWords)), in: stream)).count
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
        let inFlight = piecesClosed - pieces
        let lookAhead = lookAheads > 0
        let unfed = Double(max(0, all.count - fed)) / 16_000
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
        var tailSeconds = 0.0
        var tailWords = 0
        if !fallback, heardAfterCut || end - lastCut >= Self.minTail {
            do {
                let raw = heard(try await recognize(Self.padded(all[lastCut..<end])))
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
            recognized(heard(try await recognize(all)), flushNow: false)
        }
        let sttSeconds = Date().timeIntervalSince(t0)
        let t1 = Date()
        await polishChain?.value
        let polishWait = Date().timeIntervalSince(t1)
        // A last sentence of the pieces the words after them go on with is polished again with them (`polishNext`).
        flush(all: true)
        await polishChain?.value
        return Result(
            text: units.map(\.text).joined(separator: " "),
            recognized: units.map(\.recognized).joined(separator: " "),
            outcome: units.contains { $0.outcome == .polished } ? .polished : units.first?.outcome ?? .off,
            reusedChars: units.filter(\.beforeStop).reduce(0) { $0 + $1.text.count },
            newChars: units.filter { !$0.beforeStop }.reduce(0) { $0 + $1.text.count },
            trimmed: trimmed, sttSeconds: sttSeconds, polishSeconds: Date().timeIntervalSince(t1), piecesBeforeStop: pieces,
            fallback: fallback, sttWait: sttWait, polishWait: polishWait, tailSeconds: tailSeconds, tailWords: tailWords,
            inFlightAtStop: inFlight, lookAheadAtStop: lookAhead, unfedAtStop: unfed, pieceReports: pieceReports,
            tailHeard: heardAfterCut)
    }

    /// `next` clearly goes on with the sentence `previous`: `previous` is unfinished or trailed off, or `next` starts in
    /// lower case (not just short).
    nonisolated static func goesOn(_ previous: String, with next: String) -> Bool {
        !endsSentence(previous) || trailsOff(previous) || next.first(where: \.isLetter)?.isLowercase == true
    }

    /// `next` joined to `previous` as one sentence: the end mark of `previous` («.», «...», «…») goes, and so does
    /// the capital letter of `next` (not of «I» or an abbreviation).
    nonisolated static func stitched(_ previous: String, _ next: String) -> String {
        var head = previous
        if head.hasSuffix("...") { head.removeLast(3) } else if head.hasSuffix("…") || head.hasSuffix(".") { head.removeLast() }
        guard let first = next.first, first.isUppercase else { return head + " " + next }
        let second = next.dropFirst().first
        let keeps = (first == "I" && !(second?.isLetter ?? false)) || (second?.isUppercase ?? false)
        return head + " " + (keeps ? next : first.lowercased() + next.dropFirst())
    }

    /// `next` probably goes on with the sentence `previous`: `previous` is unfinished (polished anyway past 150
    /// characters) or trailed off («...», «…»: tinyasr marks a pause where the speaker goes on so), or `next` starts in
    /// lower case or its first sentence is short (0.8.3: 3 words or fewer, «…свой рассказ. И отправлю.»).
    nonisolated static func continues(_ previous: String, with next: String) -> Bool {
        let first = sentences(next).first ?? next
        return !endsSentence(previous) || trailsOff(previous)
            || next.first(where: \.isLetter)?.isLowercase == true
            || PolishGuard.words(first).count <= maxShortWords
    }

    // MARK: recognition

    /// At least 1 s (Parakeet refuses shorter audio): silence is added after a short rest.
    static func padded(_ audio: ArraySlice<Float>) -> [Float] {
        Array(audio) + [Float](repeating: 0, count: max(0, 16_000 - audio.count))
    }

    private func enqueuePiece(_ range: Range<Int>) {
        let audio = Self.padded(buffer[range])
        let previous = sttChain
        let recognize = recognize
        piecesClosed += 1
        sttChain = Task { [weak self] in
            await previous?.value
            guard let self, !self.failed, !Task.isCancelled else { return }
            do {
                let t0 = Date()
                let raw = self.heard(try await recognize(audio))
                let words = self.recognizedWords.count
                self.pieces += 1
                self.recognized(raw)
                self.pieceReports.append(PieceReport(
                    start: Double(range.lowerBound) / 16_000, seconds: Double(range.count) / 16_000,
                    words: self.recognizedWords.count - words, recognition: Date().timeIntervalSince(t0),
                    beforeStop: !self.stopped))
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
        let recognize = recognize
        lookAheads += 1
        sttChain = Task { [weak self] in
            await previous?.value
            defer { self?.lookAheads -= 1 }
            guard let self, !self.failed, !self.stopped, !Task.isCancelled,
                  let recognition = try? await recognize(audio), let text = self.prepare(self.heard(recognition)).map(Self.joinPauses)
            else { return }
            // Joined to the text that waits, as the piece will be (`recognized`, 0.8.3).
            let pending = self.pending
            let base = pending.isEmpty || (Self.trailsOff(pending) && pending.count > Self.maxRepolish)
                ? text : Self.joinPauses(pending + " " + text)
            // Not the last sentence: it may be unfinished (the recognizer ends any audio with a full stop).
            for sentence in Self.sentences(base).dropLast() where Self.endsSentence(sentence) { self.polishAhead(sentence) }
        }
    }

    /// The text of a recognition; its unsure words join the dictation's (0.8.5).
    private func heard(_ recognition: Recognition) -> String {
        uncertain.formUnion(recognition.uncertain)
        return recognition.text
    }

    /// `flushNow`: false at stop, where `finish` flushes everything at once.
    private func recognized(_ raw: String, flushNow: Bool = true) {
        guard let text = prepare(raw) else { return }
        recognizedWords += PolishGuard.words(text).map(\.word)
        // A long sentence that trailed off was polished ahead: it is kept so, the next words are joined to it as text.
        if Self.trailsOff(pending), pending.count > Self.maxRepolish {
            polishInOrder(pending)
            pending = ""
        }
        pending = Self.joinPauses(pending.isEmpty ? text : pending + " " + text)
        if flushNow { flush(all: false) }
    }

    // MARK: polish

    /// Sends finished sentences (all of `pending` when `all`, or when it grew too long) to polish, in order. At stop
    /// (`all`) neighbouring sentences not polished ahead go to the model together: one call costs less than several.
    private func flush(all: Bool) {
        var sentences = Self.sentences(pending)
        pending = ""
        // A sentence that trailed off («...», 0.8.3) waits too: the speaker probably goes on with it in the next piece.
        if !all, let last = sentences.last, !Self.endsSentence(last) || Self.trailsOff(last) {
            let unfinished = sentences.removeLast()
            if unfinished.count < Self.maxPendingChars { pending = unfinished } else { sentences.append(unfinished) }
        }
        guard all else {
            for sentence in sentences { polishInOrder(sentence) }
            // Polished ahead, so a stop right after the pause pastes it without polishing it then.
            if Self.trailsOff(pending) { polishAhead(pending) }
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
        polishChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await self.polishNext(sentence)
            if !self.stopped { self.progress() }
        }
    }

    /// Polishes `sentence` (one or several sentences) after the units so far, with them as context. When it probably
    /// goes on with the last unit (`continues`, 0.8.3), both go to the model as one unit and the result replaces the
    /// last one; a joined answer the guard rejects leaves the last unit as it was and polishes `sentence` alone.
    private func polishNext(_ sentence: String) async {
        if let last = units.last, last.recognized.count > Self.maxRepolish,
           Self.continues(last.recognized, with: sentence) {
            // Not polished again, while recording either (a stop may come any moment and the paste would wait for it). Words that clearly go on with it — it trailed
            // off or was unfinished, or they start in lower case — are joined to it as text; a short sentence that only
            // may go on with it stays apart, as before 0.8.3.
            let alone = await polishAlone(sentence)
            guard Self.goesOn(last.recognized, with: sentence), !last.text.hasSuffix("?"), !last.text.hasSuffix("!") else {
                units.append(alone)
                return
            }
            units[units.count - 1] = Unit(
                recognized: Self.joinPauses(last.recognized + " " + sentence), text: Self.stitched(last.text, alone.text),
                outcome: last.outcome == .polished ? .polished : alone.outcome, beforeStop: alone.beforeStop)
            return
        }
        if let last = units.last, last.recognized.count + 1 + sentence.count <= Self.maxJoinedChars,
           Self.continues(last.recognized, with: sentence) {
            let joined = Self.joinPauses(last.recognized + " " + sentence)
            let result = await polish(joined, dictationContext(upTo: units.count - 1), uncertain)
            if result.outcome != .rejected || last.outcome != .polished {
                units[units.count - 1] = Unit(recognized: joined, text: Self.trimmed(result.text), outcome: result.outcome,
                                              beforeStop: !stopped)
                return
            }
        }
        units.append(await polishAlone(sentence))
    }

    /// A sentence polished on its own after the units so far: the result polished ahead when there is one.
    private func polishAlone(_ sentence: String) async -> Unit {
        if let ready = ahead[Self.key(sentence)] {
            return Unit(recognized: sentence, text: ready.text, outcome: ready.outcome, beforeStop: true)
        }
        let result = await polish(sentence, dictationContext(upTo: units.count), uncertain)
        return Unit(recognized: sentence, text: Self.trimmed(result.text), outcome: result.outcome, beforeStop: !stopped)
    }

    /// This dictation's polished text before unit `end`, which the model gets as context (0.8.3): at most 600
    /// characters. It grows only at its end, so the model's cache keeps it and evaluates only the new text; once it is
    /// longer it starts later, at the newest units that fit in half (one re-evaluation per ~300 characters dictated,
    /// not one per sentence). A unit longer than that alone gives its last sentences. After stop it only grows.
    private func dictationContext(upTo end: Int) -> String {
        contextStart = min(contextStart, end)
        func length(from start: Int) -> Int { units[start..<end].reduce(-1) { $0 + 1 + $1.text.count } }
        // After stop it does not jump (up to 900): the paste would wait for the model to read it all again.
        if length(from: contextStart) > Self.maxContextChars + (stopped ? Self.maxJoinedChars : 0) {
            var start = end
            while start > contextStart, length(from: start - 1) <= Self.maxContextChars / 2 { start -= 1 }
            contextStart = start
        }
        guard contextStart < end else {
            return end > 0 ? PolishContext.sentenceTail(of: units[end - 1].text, fitting: Self.maxContextChars / 2) : ""
        }
        return units[contextStart..<end].map(\.text).joined(separator: " ")
    }

    /// The context the next sentence of this dictation gets; live passes polish with it too, so they share the
    /// model's cache with the pipeline's passes.
    public func dictationContext() -> String { dictationContext(upTo: units.count) }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func polishAhead(_ sentence: String) {
        let key = Self.key(sentence)
        guard ahead[key] == nil, !aheadQueued.contains(key) else { return }
        aheadQueued.insert(key)
        let previous = polishChain
        polishChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            // Not started by the stop: `finish` polishes it together with its neighbours in one call.
            guard !self.stopped else {
                self.aheadQueued.remove(key)
                return
            }
            let result = await self.polish(sentence, self.dictationContext(), self.uncertain)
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

    /// The recognizer marks a pause the speaker went on after with «...» and starts the words after it with a capital
    /// letter (tinyasr: every piece of a pass is a new sentence for it): «Добавил даже себе... Новый шорткат» (0.8.3).
    /// Both go, so the sentence reads and is polished as one: «Добавил даже себе новый шорткат», «торопимся... С этой»
    /// → «торопимся с этой». The English «I» and an abbreviation («API») keep their capital and the mark (the model
    /// decides there), and so do words in lower case after it. A name loses its capital here; polish restores it.
    nonisolated static func joinPauses(_ text: String) -> String {
        guard text.contains("...") || text.contains("…"),
              let regex = try? NSRegularExpression(pattern: #"(?<=[\p{L}\p{N}])(?:\.\.\.|…)\s+(?!I\b)(\p{Lu})(?!\p{Lu})"#)
        else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result), let letter = Range(match.range(at: 1), in: result) else { continue }
            result.replaceSubrange(whole, with: " " + result[letter].lowercased())
        }
        return result
    }

    /// Ends in «...» or «…» (a closing quote or bracket aside): tinyasr marks so a pause the speaker goes on after.
    nonisolated static func trailsOff(_ text: String) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        while let last = trimmed.last, "»\")”".contains(last) { trimmed.removeLast() }
        return trimmed.hasSuffix("...") || trimmed.hasSuffix("…")
    }

    /// Splits after . ? ! (and a closing quote or bracket after them) followed by a space. Not after «...» or «…»
    /// (0.8.3): inside a text that is a pause, not the end of a sentence; it still ends the text's last sentence.
    nonisolated static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            current.append(c)
            let next = i + 1 < chars.count ? chars[i + 1] : " "
            if next.isWhitespace, endsSentence(current), !trailsOff(current) {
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
