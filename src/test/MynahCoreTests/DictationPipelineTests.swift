// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.4, R58): I dictate a long text, then sit silent for a while and press ⌥W. The text is pasted
// almost at once (target ≤ ~0.6 s from the key to the paste), however long the dictation and the pause were.
// Mynah recognizes and polishes the dictation in pieces while I speak: each time I pause for a moment, the
// speech before the pause is recognized, and every finished sentence is polished. When I stop, only the
// speech after the last pause is left to recognize and polish; the silence at the end is cut off first, so a
// long pause costs nothing. If recognizing a piece fails, the whole recording is recognized in one pass, as
// before. While the polish model is not ready, the recognized text is pasted.
// 0.8.1: the speech after the last piece is always recognized at stop (quiet last words are not lost); only the
// silence 3 s after speech the pause detector heard there is cut off. A long silence costs little to recognize.

import Accelerate
import Foundation
import Testing
@testable import MynahCore

private let rate = 16_000

/// Loud tone = speech (each `word` its own pitch, so the fake recognizer can tell them apart), faint noise = silence.
/// Vectorized: these suites run on the main actor next to tests that measure time, so the audio must be cheap to make.
private func tone(_ seconds: Double, step: Float, amplitude: Float) -> [Float] {
    let count = Int(seconds * Double(rate))
    guard count > 0 else { return [] }
    let phases = vDSP.multiply(step, (0..<count).map(Float.init))
    return vDSP.multiply(amplitude, vForce.sin(phases))
}

private func speech(_ seconds: Double, word: Int = 0) -> [Float] {
    tone(seconds, step: 0.05 * Float(word + 1), amplitude: 0.3)
}

private func silence(_ seconds: Double) -> [Float] {
    tone(seconds, step: 1.3, amplitude: 0.0008)
}

@Suite("Pauses split the recording")
struct PauseSegmenterTests {
    @Test("a pause of 0.6 s or more after at least 1 s of speech splits the recording inside the pause")
    func cutsAtPause() {
        var s = PauseSegmenter()
        let audio = speech(2) + silence(0.8) + speech(2)
        let cuts = s.feed(audio[...])
        #expect(cuts.count == 1)
        let cut = cuts[0]
        #expect(cut > 2 * rate && cut < Int(2.8 * Double(rate)))
    }

    @Test("short pauses between words (under 0.6 s) do not split")
    func shortPauseNoCut() {
        var s = PauseSegmenter()
        #expect(s.feed((speech(2) + silence(0.3) + speech(2) + silence(0.4) + speech(1))[...]).isEmpty)
    }

    @Test("once the open piece is 8 s long, a pause of 0.3 s is enough to split (little is left for the stop)")
    func longPieceShorterPause() {
        var s = PauseSegmenter()
        let cuts = s.feed((speech(3) + silence(0.35) + speech(5.5) + silence(0.35) + speech(2) + silence(0.35) + speech(1))[...])
        #expect(cuts.count == 1)  // not after 3 s, but after 8.85 s; the next piece is short again
        let cut = cuts.first ?? 0
        #expect(cut > Int(8.85 * Double(rate)) && cut < Int(9.2 * Double(rate)))
    }

    @Test("a pause right after less than 1 s of speech does not split (a word, then a breath)")
    func tooLittleSpeech() {
        var s = PauseSegmenter()
        #expect(s.feed((speech(0.5) + silence(1) + speech(2))[...]).isEmpty)
    }

    @Test("audio fed in small chunks splits at the same place as fed at once")
    func chunked() {
        let audio = speech(1.5) + silence(1) + speech(1.5) + silence(1) + speech(1)
        var whole = PauseSegmenter()
        let expected = whole.feed(audio[...])
        var parts = PauseSegmenter()
        var cuts: [Int] = []
        for start in stride(from: 0, to: audio.count, by: 1_600) {
            cuts += parts.feed(audio[start..<min(start + 1_600, audio.count)])
        }
        #expect(cuts == expected)
        #expect(expected.count == 2)
    }

    @Test("the end of the last speech is known, so the silence at the end can be cut off")
    func speechEnd() {
        var s = PauseSegmenter()
        _ = s.feed((speech(2) + silence(5))[...])
        let end = s.speechEnd ?? 0
        #expect(end >= 2 * rate - 320 && end <= 2 * rate + 320)
    }

    @Test("a short pause (0.2 s) after some speech is noted without splitting, once per pause")
    func shortPause() {
        var s = PauseSegmenter()
        #expect(s.feed((speech(1) + silence(0.4) + speech(1) + silence(0.1) + speech(0.2))[...]).isEmpty)
        #expect(s.shortPauses == 1)
        #expect(s.lastShortPause > rate && s.lastShortPause < Int(1.4 * Double(rate)))
    }

    @Test("silence alone is never taken for speech")
    func silenceOnly() {
        var s = PauseSegmenter()
        #expect(s.feed(silence(3)[...]).isEmpty)
        #expect(s.speechEnd == nil)
    }
}

/// A fake recognizer: hears each loud stretch of the audio as `words[pitch]` (see `speech(_:word:)`) and remembers
/// how much audio it got per call.
private actor FakeRecognizer {
    let words: [String]
    var calls: [Int] = []
    var failOn: Int?
    /// Like Parakeet, which refuses audio shorter than 1 s.
    var minSamples = 0

    init(_ words: [String], failOn: Int? = nil, minSamples: Int = 0) {
        self.words = words
        self.failOn = failOn
        self.minSamples = minSamples
    }

    func transcribe(_ samples: [Float]) throws -> String {
        calls.append(samples.count)
        if let failOn, calls.count == failOn { throw CancellationError() }
        if samples.count < minSamples { throw CancellationError() }
        // Loud 20 ms frames, grouped into stretches; the pitch of a stretch picks the word.
        let frames = stride(from: 0, to: samples.count, by: 320).map { start in
            vDSP.maximumMagnitude(samples[start..<min(start + 320, samples.count)]) > 0.05
        }
        var heard: [String] = []
        var f = 0
        while f < frames.count {
            guard frames[f] else { f += 1; continue }
            var g = f
            while g < frames.count, frames[g] { g += 1 }
            let part = samples[(f * 320)..<min(g * 320, samples.count)]
            if part.count >= 1_600 {
                // The pitch from a stretch inside the tone (its edge frames may hold some noise): cheap, so the
                // suite does not slow down tests that measure time.
                let tone = part.count >= 2_240 ? part.dropFirst(320).prefix(1_600) : part
                var crossings = 0
                var previous = tone.first ?? 0
                for x in tone.dropFirst() {
                    if (x < 0) != (previous < 0) { crossings += 1 }
                    previous = x
                }
                let index = Int((Double(crossings) / Double(tone.count) * Double.pi / 0.05).rounded()) - 1
                if words.indices.contains(index) { heard.append(words[index]) }
            }
            f = g
        }
        return heard.joined(separator: " ")
    }
}

private actor FakePolisher {
    var inputs: [String] = []
    func polish(_ text: String) -> (text: String, outcome: PolishOutcome) {
        inputs.append(text)
        return ("P(\(text))", .polished)
    }
}

/// Holds every call until `open()` (the polisher still busy with earlier text when the user stops).
private actor GatedPolisher {
    var inputs: [String] = []
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func polish(_ text: String) async -> (text: String, outcome: PolishOutcome) {
        inputs.append(text)
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        return ("P(\(text))", .polished)
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
// One test at a time: twelve pipelines at once load the pool that LivePolishTests measures time on.
@Suite("Recognize and polish while dictating (0.7.4)", .serialized)
struct DictationPipelineTests {
    private func pipeline(_ recognizer: FakeRecognizer, _ polisher: FakePolisher?) -> DictationPipeline {
        DictationPipeline(
            transcribe: { try await recognizer.transcribe($0) },
            prepare: { TranscriptCleaner.clean($0) },
            polish: { text in
                guard let polisher else { return (text, .off) }
                return await polisher.polish(text)
            })
    }

    /// Feeds audio like the recorder does (100 ms chunks) and lets the background work run after each chunk.
    private func feed(_ p: DictationPipeline, _ audio: [Float]) async {
        for start in stride(from: 0, to: audio.count, by: 1_600) {
            p.append(Array(audio[start..<min(start + 1_600, audio.count)]))
            await p.idle()
        }
    }

    @Test("speech before each pause is recognized and polished while recording; at stop only the rest is")
    func piecesWhileRecording() async throws {
        let recognizer = FakeRecognizer(["The first sentence is here.", "The second one comes next.", "The third one ends it."])
        let polisher = FakePolisher()
        let p = pipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1) + silence(1) + speech(1.5, word: 2)
        await feed(p, audio)
        #expect(await polisher.inputs == ["The first sentence is here.", "The second one comes next."])

        let result = try await p.finish(audio)
        #expect(await polisher.inputs == ["The first sentence is here.", "The second one comes next.", "The third one ends it."])
        #expect(result.text == "P(The first sentence is here.) P(The second one comes next.) P(The third one ends it.)")
        #expect(result.recognized == "The first sentence is here. The second one comes next. The third one ends it.")
        #expect(result.outcome == .polished)
        #expect(result.reusedChars == "P(The first sentence is here.)P(The second one comes next.)".count)
        #expect(result.newChars == "P(The third one ends it.)".count)
    }

    @Test("a piece that ends mid-sentence waits and is polished together with the next one")
    func midSentence() async throws {
        let recognizer = FakeRecognizer(["I think that", "we can ship it.", "That is all for today."])
        let polisher = FakePolisher()
        let p = pipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1) + silence(1) + speech(1.5, word: 2)
        await feed(p, audio)
        #expect(await polisher.inputs == ["I think that we can ship it."])
        let result = try await p.finish(audio)
        #expect(result.text == "P(I think that we can ship it.) P(That is all for today.)")
    }

    @Test("finished sentences are polished one by one, each once")
    func sentenceBySentence() async throws {
        let recognizer = FakeRecognizer(["This is sentence one. This is sentence two.", "This is sentence three."])
        let polisher = FakePolisher()
        let p = pipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == ["This is sentence one.", "This is sentence two.", "This is sentence three."])
        #expect(result.text == "P(This is sentence one.) P(This is sentence two.) P(This is sentence three.)")
    }

    @Test("at a short pause the sentences heard so far but the last (it may be unfinished) are polished ahead")
    func shortPauseAhead() async throws {
        let recognizer = FakeRecognizer(["Alpha is the first one.", "Beta is the second one.", "Gamma is the last."])
        let polisher = FakePolisher()
        let p = pipeline(recognizer, polisher)
        // Pauses of 0.3 s: too short to split the recording, long enough to look ahead.
        let audio = speech(2, word: 0) + silence(0.3) + speech(2, word: 1) + silence(0.3) + speech(1, word: 2)
        await feed(p, audio)
        #expect(await polisher.inputs == ["Alpha is the first one."])
        let result = try await p.finish(audio)
        // At stop the sentences not polished ahead go to the model in one call.
        #expect(await polisher.inputs == ["Alpha is the first one.", "Beta is the second one. Gamma is the last."])
        #expect(result.text == "P(Alpha is the first one.) P(Beta is the second one. Gamma is the last.)")
        #expect(result.reusedChars == "P(Alpha is the first one.)".count)
        #expect(result.newChars == "P(Beta is the second one. Gamma is the last.)".count)
    }

    @Test("a sentence queued to be polished ahead but not started by the stop goes into the one call at stop")
    func aheadNotStartedJoinsStopCall() async throws {
        let recognizer = FakeRecognizer(["Alpha is the first one.", "Beta is the second one.", "Gamma is the third one.",
                                         "Delta is the last one."])
        let polisher = GatedPolisher()  // holds the first call (the first piece) until the stop
        let p = DictationPipeline(
            transcribe: { samples in
                let text = try await recognizer.transcribe(samples)
                if text.contains("Delta") { await polisher.open() }  // only the stop's tail hears the last word
                return text
            },
            prepare: { TranscriptCleaner.clean($0) },
            polish: { await polisher.polish($0) })
        // A long pause after the first sentence (a piece), then short pauses (look-ahead), then the last word.
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1) + silence(0.3) + speech(2, word: 2)
            + silence(0.3) + speech(1, word: 3)
        for start in stride(from: 0, to: audio.count, by: 1_600) {
            p.append(Array(audio[start..<min(start + 1_600, audio.count)]))
            await p.recognitionIdle()
        }
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == ["Alpha is the first one.",
                                          "Beta is the second one. Gamma is the third one. Delta is the last one."])
        #expect(result.text == "P(Alpha is the first one.) P(Beta is the second one. Gamma is the third one. Delta is the last one.)")
    }

    @Test("when nothing was said after the last piece, the rest is recognized once at stop and adds nothing (no one-pass fallback)")
    func nothingAfterLongPiece() async throws {
        let recognizer = FakeRecognizer(["Long sentence."], minSamples: rate)
        let p = pipeline(recognizer, FakePolisher())
        // A long piece is split at a 0.3 s pause, right after the speech; then only silence.
        let audio = speech(9) + silence(3)
        await feed(p, audio)
        let callsBeforeStop = await recognizer.calls.count
        let result = try await p.finish(audio)
        #expect(!result.fallback)
        #expect(await recognizer.calls.count == callsBeforeStop + 1)
        #expect(result.text == "P(Long sentence.)")
    }

    @Test("a rest shorter than 1 s is padded with silence, so a recognizer that needs 1 s still hears it")
    func shortRestPadded() async throws {
        let recognizer = FakeRecognizer(["The first one is here.", "Then the second one."], minSamples: rate)
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(2, word: 0) + silence(0.66) + speech(0.3, word: 1)  // the rest after the piece: 0.66 s
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(!result.fallback)
        #expect(result.text == "P(The first one is here.) P(Then the second one.)")
    }

    @Test("a long silence at the end after the last piece is recognized once and adds nothing")
    func trailingSilenceTrimmed() async throws {
        let recognizer = FakeRecognizer(["Hello", "there."])
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(2, word: 0) + silence(0.4) + speech(0.5, word: 1) + silence(0.2)
        let long = audio + silence(20)
        await feed(p, long)
        let result = try await p.finish(long)
        #expect(!result.fallback)
        #expect(result.tailWords == 0)
        #expect(result.text == "P(Hello there.)")
    }

    @Test("after a long pause at the end nothing is left to polish at stop; the pause is recognized once and adds nothing")
    func longPauseNothingLeft() async throws {
        let recognizer = FakeRecognizer(["All of it."])
        let polisher = FakePolisher()
        let p = pipeline(recognizer, polisher)
        let audio = speech(3) + silence(15)
        await feed(p, audio)
        let calls = await recognizer.calls.count
        #expect(await polisher.inputs == ["All of it."])
        let result = try await p.finish(audio)
        #expect(await recognizer.calls.count == calls + 1)
        #expect(await polisher.inputs.count == 1)
        #expect(result.text == "P(All of it.)")
        #expect(result.newChars == 0)
    }

    @Test("without any pause the whole recording is recognized once at stop, as before")
    func noPause() async throws {
        let recognizer = FakeRecognizer(["One go."])
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(4)
        await feed(p, audio)
        #expect(await recognizer.calls.isEmpty)
        let result = try await p.finish(audio)
        #expect(await recognizer.calls == [audio.count])
        #expect(result.text == "P(One go.)")
    }

    @Test("if recognizing a piece fails, the whole recording is recognized in one pass at stop")
    func fallbackOnFailure() async throws {
        let recognizer = FakeRecognizer(["Whole", "recording."], failOn: 2)  // 1: the look-ahead at the short pause
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await recognizer.calls.last == audio.count)
        #expect(result.text == "P(Whole recording.)")
        #expect(result.fallback)
    }

    @Test("while the polish model is not ready, the recognized text is pasted")
    func polishOff() async throws {
        let recognizer = FakeRecognizer(["First.", "Second."])
        let p = pipeline(recognizer, nil)
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.text == "First. Second.")
        #expect(result.outcome == .off)
    }

    // User story (0.8.1): I finish a long dictation with a few quiet words, more quietly than the pause detector
    // hears, and press ⌥W right after them. Those last words are pasted too: the speech after the last piece is
    // always recognized at stop, whatever the pause detector heard; on real silence the recognizer returns nothing.

    /// A recognizer that hears quieter speech than the pause detector (Parakeet and tinyasr normalize the audio):
    /// `quiet(_:word:)` is speech to it, `silence(_:)` is not.
    private func sensitivePipeline(_ recognizer: FakeRecognizer, _ polisher: FakePolisher) -> DictationPipeline {
        DictationPipeline(
            transcribe: { samples in try await recognizer.transcribe(vDSP.multiply(Float(40), samples)) },
            prepare: { TranscriptCleaner.clean($0) },
            polish: { await polisher.polish($0) })
    }

    /// Speech below the pause detector's threshold (RMS 0.0014 against ~0.0018 over this noise floor).
    private func quiet(_ seconds: Double, word: Int) -> [Float] {
        tone(seconds, step: 0.05 * Float(word + 1), amplitude: 0.002)
    }

    @Test("quiet last words after the last piece, too quiet for the pause detector, are recognized at stop")
    func quietTailRecognized() async throws {
        let recognizer = FakeRecognizer(["The first one is here.", "Tail words come last."])
        let polisher = FakePolisher()
        let p = sensitivePipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + quiet(1.2, word: 1) + silence(0.3)
        await feed(p, audio)
        #expect(await polisher.inputs == ["The first one is here."])  // the piece before the pause was closed while recording
        let result = try await p.finish(audio)
        #expect(!result.fallback)
        #expect(result.text == "P(The first one is here.) P(Tail words come last.)")
        #expect(result.tailWords == 4)
        #expect(result.tailSeconds > 1.9 && result.tailSeconds < 2.3)  // the rest after the piece (cut 0.3 s into the pause)
    }

    @Test("a sentence the last piece left unfinished is polished together with the quiet words after it")
    func quietTailFinishesPendingSentence() async throws {
        let recognizer = FakeRecognizer(["I think that", "we can ship it."])
        let polisher = FakePolisher()
        let p = sensitivePipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + quiet(1.2, word: 1) + silence(0.3)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == ["I think that we can ship it."])
        #expect(result.text == "P(I think that we can ship it.)")
    }

    @Test("a last sentence that trailed off (…) is polished again as a whole with the words after it")
    func trailedOffSentencePolishedAgainWithTail() async throws {
        let recognizer = FakeRecognizer(["So he stands...", "Right by the window."])
        let polisher = FakePolisher()
        let p = sensitivePipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + quiet(1.2, word: 1) + silence(0.3)
        await feed(p, audio)
        #expect(await polisher.inputs == ["So he stands..."])  // polished while recording: it looked finished
        let result = try await p.finish(audio)
        #expect(await polisher.inputs.last == "So he stands right by the window.")
        #expect(result.text == "P(So he stands right by the window.)")
        #expect(result.recognized == "So he stands right by the window.")
        #expect(result.reusedChars == 0)
    }

    @Test("a last sentence the words after it continue (they start in lower case) is polished again as a whole")
    func lowercaseTailContinuesSentence() async throws {
        let recognizer = FakeRecognizer(["He stands.", "by the window."])
        let polisher = FakePolisher()
        let p = sensitivePipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + quiet(1.2, word: 1) + silence(0.3)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.text == "P(He stands. by the window.)")
    }

    @Test("a last sentence continued by the words after it is polished again as a whole even when the same words were polished ahead")
    func continuedSentencePolishedAheadIsPolishedAgain() async throws {
        let recognizer = FakeRecognizer(["We are going home now.", "unused", "by the window."])
        let polisher = FakePolisher()
        let p = sensitivePipeline(recognizer, polisher)
        // The sentence twice: the look-ahead at the short pause in the long one polishes the first ahead; then the piece.
        let audio = speech(2, word: 0) + silence(0.3) + speech(2, word: 0) + silence(1) + quiet(1.2, word: 2) + silence(0.3)
        await feed(p, audio)
        #expect(await polisher.inputs == ["We are going home now."])  // polished ahead once, reused for both sentences of the piece
        let result = try await p.finish(audio)
        #expect(result.text == "P(We are going home now.) P(We are going home now. by the window.)")
    }

    @Test("a sentence polished unfinished because it grew past 150 characters is polished again with the words after it")
    func longUnfinishedContinues() {
        let long = String(repeating: "word ", count: 40) + "and"
        #expect(DictationPipeline.continues(long, with: "Then it ends."))
        #expect(!DictationPipeline.continues("It ended.", with: "Then a new one."))
    }

    @Test("10 s after the last piece in which the pause detector heard nothing are recognized while recording, so the stop recognizes at most 10 s")
    func longUnheardStretchRecognizedWhileRecording() async throws {
        let recognizer = FakeRecognizer(["The first one is here.", "Quiet words come after it."])
        let polisher = FakePolisher()
        let p = sensitivePipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1) + quiet(1.2, word: 1) + silence(10.5)  // a 10 s piece, then 1.5 s
        await feed(p, audio)
        #expect(await polisher.inputs == ["The first one is here.", "Quiet words come after it."])  // the quiet words, while recording
        let result = try await p.finish(audio)
        #expect(result.text == "P(The first one is here.) P(Quiet words come after it.)")
        #expect(result.tailSeconds > 0 && result.tailSeconds <= 10)
        #expect(result.tailWords == 0)
    }

    @Test("silence after speech heard after the last piece is cut 3 s after that speech, not sooner (quiet words may follow it)")
    func silenceCutWithMargin() async throws {
        let recognizer = FakeRecognizer(["The first one is here.", "Then the second one."])
        let p = pipeline(recognizer, FakePolisher())
        // The last words (0.8 s) are too short to close a piece; the cut of the first piece is 0.3 s into the pause.
        let audio = speech(2, word: 0) + silence(1) + speech(0.8, word: 1) + silence(5)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.text == "P(The first one is here.) P(Then the second one.)")
        #expect(result.tailSeconds > 4.45 && result.tailSeconds < 4.6)  // 2.3 s → 3.8 s speech end + 3 s
        #expect(result.trimmed > 1.95 && result.trimmed < 2.1)
        #expect(await recognizer.calls.last == Int(result.tailSeconds * Double(rate)))
    }

    @Test("the live bar gets the text recognized and polished so far after each piece")
    func progressForBar() async {
        let recognizer = FakeRecognizer(["First.", "Second."])
        let p = pipeline(recognizer, FakePolisher())
        var shown: [String] = []
        p.onProgress = { committed, _ in shown.append(committed) }
        await feed(p, speech(2, word: 0) + silence(1) + speech(2, word: 1))
        #expect(shown.last == "P(First.)")
        #expect(p.recognizedWords == ["first"])
    }
}

@Suite("Live bar text after the recognized pieces")
struct LiveTailTests {
    @Test("the bar shows the stream's words after the words already recognized in pieces")
    func tail() {
        #expect(LiveTranscript.tail(afterWords: ["one", "two", "three"], in: "One two three four five") == "four five")
    }

    @Test("when the stream heard one word more or less than the pieces, the cut follows the last matching words")
    func tailAligned() {
        #expect(LiveTranscript.tail(afterWords: ["we", "meet", "on", "tuesday"], in: "We will meet on Tuesday at ten")
                == "at ten")
        #expect(LiveTranscript.tail(afterWords: ["a", "b", "c", "d"], in: "") == "")
    }
}

// User story (0.8.3, rolling polish): I dictate in bursts, pausing mid-phrase. The recognizer ends a burst with «...»
// and starts the next one with a capital letter, and the polished text used to keep those breaks: «Добавил даже
// себе. Новый шорткат». Now polish works «по нарастающей»: every sentence is polished with the text of this dictation
// polished so far as its context (after the earlier text in the window). «...» where the recognizer paused is not
// the end of a sentence: a piece that ends so waits for the next one, and «... Новый» becomes «новый» before polish,
// so the sentence is polished once, whole. A fragment that probably goes on with the sentence before it — it starts
// in lower case, or it is short (3 words or fewer) — is polished together with that sentence as one unit; the result
// replaces the previous sentence, in the pasted text and in the live bar.

/// Returns the text as it got it, polished: what the pasted text is made of shows directly.
private actor EchoPolisher {
    var inputs: [String] = []
    func polish(_ text: String) -> (text: String, outcome: PolishOutcome) {
        inputs.append(text)
        return (text, .polished)
    }
}

/// Records what each call got: the text to polish and the text of this dictation polished before it.
private actor ContextPolisher {
    var calls: [(text: String, dictation: String)] = []
    func polish(_ text: String, dictation: String) -> (text: String, outcome: PolishOutcome) {
        calls.append((text, dictation))
        return ("P(\(text))", .polished)
    }
    var inputs: [String] { calls.map(\.text) }
}

@MainActor
@Suite("Rolling polish: the dictation so far is the context, fragments are joined (0.8.3)", .serialized)
struct RollingPolishTests {
    private func pipeline(_ recognizer: FakeRecognizer, _ polisher: ContextPolisher) -> DictationPipeline {
        DictationPipeline(
            transcribe: { try await recognizer.transcribe($0) },
            prepare: { TranscriptCleaner.clean($0) },
            contextualPolish: { await polisher.polish($0, dictation: $1) })
    }

    private func feed(_ p: DictationPipeline, _ audio: [Float]) async {
        for start in stride(from: 0, to: audio.count, by: 1_600) {
            p.append(Array(audio[start..<min(start + 1_600, audio.count)]))
            await p.idle()
        }
    }

    /// Each fragment its own piece: 2 s of speech, then a 1 s pause.
    private func pieces(_ count: Int) -> [Float] {
        (0..<count).flatMap { speech(2, word: $0) + silence(1) }
    }

    /// Live case (s60): «…это будет Маша...» waited for the next piece; 0.8.2 polished «Но ей нужен помощник.» ahead at a
    /// short pause, 0.8.3 did not (the waiting sentence would be joined to it), so the stop polished it. A look-ahead
    /// joins the waiting sentence the same way the piece will.
    @Test("at a short pause, a sentence that waits after «...» is polished ahead together with the words that go on with it")
    func lookAheadJoinsWaiting() async throws {
        let recognizer = FakeRecognizer(["So we agreed...", "That we ship in March.", "And that is all.", "Thanks."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        // A piece, then short pauses (look-ahead), then the last words; all after the piece is recognized at stop.
        let audio = speech(2, word: 0) + silence(1) + speech(2, word: 1) + silence(0.3) + speech(2, word: 2)
            + silence(0.3) + speech(1, word: 3)
        await feed(p, audio)
        #expect(await polisher.inputs == ["So we agreed...", "So we agreed that we ship in March."])
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == ["So we agreed...", "So we agreed that we ship in March.", "And that is all. Thanks."])
        #expect(result.text == "P(So we agreed that we ship in March.) P(And that is all. Thanks.)")
    }

    @Test("the owner's dictation: fragments after «...», short ones and the last words are polished with the sentence they go on with")
    func ownersDictation() async throws {
        let fragments = ["Я обновился.", "Добавил даже себе...", "Новый шорткат, решил проверить, как работает...",
                         "Новое распознавание.", "Интересно, она работает.", "Наверное, на этом завершу свой рассказ.",
                         "И отправлю."]
        let recognizer = FakeRecognizer(fragments)
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(6) + speech(1.5, word: 6)
        await feed(p, audio)
        let result = try await p.finish(audio)
        let second = "Добавил даже себе новый шорткат, решил проверить, как работает новое распознавание. Интересно, она работает."
        let last = "Наверное, на этом завершу свой рассказ. И отправлю."
        #expect(result.text == "P(Я обновился.) P(\(second)) P(\(last))")
        #expect(result.recognized == "Я обновился. \(second) \(last)")
        // The last unit was polished with the ones before it as its context; the first one had none.
        #expect(await polisher.calls.last?.text == last)
        #expect(await polisher.calls.last?.dictation == "P(Я обновился.) P(\(second))")
        #expect(await polisher.calls.first?.dictation == "")
    }

    @Test("a piece that trailed off («...») waits for the next one; «... To» becomes «to», and the sentence is polished once, whole")
    func afterTrailedOff() async throws {
        let recognizer = FakeRecognizer(["We added a new shortcut...", "To check the new recognition.", "It works fine today."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(2) + speech(1.5, word: 2)
        await feed(p, audio)
        // The first piece alone is polished ahead only, for a stop right after it.
        #expect(await polisher.inputs == ["We added a new shortcut...", "We added a new shortcut to check the new recognition."])
        let result = try await p.finish(audio)
        #expect(result.text == "P(We added a new shortcut to check the new recognition.) P(It works fine today.)")
        #expect(await polisher.calls.last?.dictation == "P(We added a new shortcut to check the new recognition.)")
    }

    @Test("a piece that trailed off is polished ahead, so a stop right after it pastes that without polishing again")
    func trailedOffThenStop() async throws {
        let recognizer = FakeRecognizer(["Hello there, I wanted to say..."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = speech(2, word: 0) + silence(1.5)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == ["Hello there, I wanted to say..."])
        #expect(result.text == "P(Hello there, I wanted to say...)")
        #expect(result.newChars == 0)
    }

    @Test("a fragment that starts in lower case is polished with the sentence before it")
    func lowercaseFragment() async throws {
        let recognizer = FakeRecognizer(["We added a new shortcut.", "and checked how it works now.", "Then it was late."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(2) + speech(1.5, word: 2)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.text == "P(We added a new shortcut. and checked how it works now.) P(Then it was late.)")
    }

    @Test("a short fragment (3 words or fewer) is polished with the sentence before it; a longer one is not")
    func shortFragment() async throws {
        let recognizer = FakeRecognizer(["I will finish my story here.", "And send it.", "Tomorrow we talk again."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(2) + speech(1.5, word: 2)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.text == "P(I will finish my story here. And send it.) P(Tomorrow we talk again.)")
        #expect(DictationPipeline.continues("I will finish my story here.", with: "And send it."))
        #expect(!DictationPipeline.continues("I will finish my story here.", with: "Tomorrow we talk again."))
    }

    @Test("every sentence gets the text of this dictation polished before it as its context")
    func dictationContext() async throws {
        let recognizer = FakeRecognizer(["The first sentence is here.", "The second one comes next.", "The third one ends it."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(2) + speech(1.5, word: 2)
        await feed(p, audio)
        _ = try await p.finish(audio)
        let calls = await polisher.calls
        #expect(calls.map(\.dictation) == ["", "P(The first sentence is here.)",
                                            "P(The first sentence is here.) P(The second one comes next.)"])
    }

    @Test("the live bar shows the joined unit in place of the sentence it replaced")
    func barShowsReplacedSentence() async {
        let recognizer = FakeRecognizer(["We added a new shortcut.", "and checked how it works now."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        var shown: [String] = []
        p.onProgress = { committed, _ in shown.append(committed) }
        await feed(p, pieces(2))
        #expect(shown.last == "P(We added a new shortcut. and checked how it works now.)")
    }

    @Test("«...» inside recognized text is a pause, not the end of a sentence; at the end of the text it still ends one")
    func ellipsisIsAPause() {
        #expect(DictationPipeline.sentences("Добавил даже себе... Новый шорткат. Всё.") == ["Добавил даже себе... Новый шорткат.", "Всё."])
        #expect(DictationPipeline.sentences("So he stands… Right here. Yes.") == ["So he stands… Right here.", "Yes."])
        #expect(DictationPipeline.sentences("He went on...") == ["He went on..."])
        #expect(DictationPipeline.endsSentence("He went on..."))
        // The recognizer starts the words after its pause with a capital letter: that goes, with the pause mark.
        #expect(DictationPipeline.joinPauses("Добавил даже себе... Новый шорткат.") == "Добавил даже себе новый шорткат.")
        #expect(DictationPipeline.joinPauses("So he stands… Right here.") == "So he stands right here.")
        #expect(DictationPipeline.joinPauses("Мы торопимся... С этой фичей, допишем тесты на конвейер... И на полировку.")
                == "Мы торопимся с этой фичей, допишем тесты на конвейер и на полировку.")
        // The English «I» and an abbreviation keep their capital, and the mark stays for the model.
        #expect(DictationPipeline.joinPauses("I was thinking... I went home.") == "I was thinking... I went home.")
        #expect(DictationPipeline.joinPauses("I was thinking... I'm home.") == "I was thinking... I'm home.")
        #expect(DictationPipeline.joinPauses("Use the... API now.") == "Use the... API now.")
        #expect(DictationPipeline.joinPauses("Ну... не знаю.") == "Ну... не знаю.")
    }

    @Test("the context of this dictation stays at most 600 characters and mostly only grows, so the model's cache is reused")
    func contextWindow() async throws {
        let sentences = (0..<12).map { "Sentence number \($0) is a long one with many words in it, to fill the window up." }
        let recognizer = FakeRecognizer(sentences)
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(11) + speech(1.5, word: 11)
        await feed(p, audio)
        _ = try await p.finish(audio)
        let contexts = await polisher.calls.map(\.dictation)
        #expect(contexts.count == 12)
        #expect(contexts.dropLast().allSatisfy { $0.count <= 600 })  // the stop's call may go past it, see below
        #expect(contexts.last?.isEmpty == false)
        // Only a jump (dropping at least half) may change the start; otherwise the next context extends the previous one.
        var jumps = 0
        for (a, b) in zip(contexts, contexts.dropFirst()) where !b.hasPrefix(a) {
            jumps += 1
            #expect(b.count <= 300 + 100)
        }
        #expect(jumps >= 1 && jumps <= 3)
    }

    /// Live case (s60): the context jumped right at stop (505 → 272 characters), so the model read the whole context
    /// again while I waited for the paste. After stop the context only grows (up to 900 characters): the cache keeps it.
    @Test("after stop the context of this dictation does not jump: it extends the previous one, at most 900 characters")
    func contextDoesNotJumpAtStop() async throws {
        let sentences = (0..<9).map { "Sentence number \($0) is a long one with many words in it, to fill the window up." }
        let recognizer = FakeRecognizer(sentences)
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(8) + speech(1.5, word: 8)  // the 9th sentence is the rest recognized at stop
        await feed(p, audio)
        _ = try await p.finish(audio)
        let contexts = await polisher.calls.map(\.dictation)
        try #require(contexts.count == 9)
        #expect(contexts[7].count <= 600)
        #expect(contexts[8].count > 600)  // while recording this one would have jumped
        #expect(contexts[8].hasPrefix(contexts[7]))
        #expect(contexts[8].count <= 900)
    }

    @Test("a fragment after a long unit that trailed off is polished alone and joined to it as text, without the pause mark and the capital letter")
    func joinedAfterLongTrailedOffUnit() async throws {
        // Past 150 characters a sentence that trailed off is polished without waiting; the next piece then joins it.
        let long = String(repeating: "word ", count: 32) + "with the settings we came to as a result..."
        let recognizer = FakeRecognizer([long, "Of our calibrations."])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(2)
        await feed(p, audio)
        let result = try await p.finish(audio)
        let joined = String(long.dropLast(3)) + " of our calibrations."
        #expect(await polisher.inputs == [long, "Of our calibrations."])
        #expect(result.recognized == joined)
    }

    // At stop the paste waits for the model, so it writes again at most ~100 characters it had already polished: a
    // fragment that goes on with a longer sentence is polished alone and joined to it as text («...в результате» +
    // «Наших калибровок.» → «...в результате наших калибровок.»); a short one after a longer sentence stays apart.

    private func echoPipeline(_ recognizer: FakeRecognizer, _ polisher: EchoPolisher) -> DictationPipeline {
        DictationPipeline(transcribe: { try await recognizer.transcribe($0) }, prepare: { TranscriptCleaner.clean($0) },
                          polish: { await polisher.polish($0) })
    }

    @Test("at stop, words that go on with a sentence over 100 characters are polished alone and joined to it as text")
    func stitchedAtStop() async throws {
        let long = String(repeating: "word ", count: 32) + "with the settings we came to as a result..."
        let recognizer = FakeRecognizer([long, "Of our calibrations."])
        let polisher = EchoPolisher()
        let p = echoPipeline(recognizer, polisher)
        let audio = pieces(1) + speech(1.5, word: 1)  // the second fragment is the rest recognized at stop
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == [long, "Of our calibrations."])
        #expect(result.text == String(long.dropLast(3)) + " of our calibrations.")
        #expect(result.recognized == String(long.dropLast(3)) + " of our calibrations.")
    }

    @Test("at stop, a sentence over 100 characters that trailed off and waits is kept as polished ahead; the rest joins it as text")
    func pendingStitchedAtStop() async throws {
        let waiting = "Hello there, I wanted to say that the new shortcut works well and the recognition is fine today, but..."
        let recognizer = FakeRecognizer([waiting, "Then I stopped."])
        let polisher = EchoPolisher()
        let p = echoPipeline(recognizer, polisher)
        let audio = pieces(1) + speech(1.5, word: 1)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == [waiting, "Then I stopped."])
        #expect(result.text == "Hello there, I wanted to say that the new shortcut works well and the recognition is fine today, but then I stopped.")
    }

    /// Live case (hook): «…к которым мы пришли в результате...» was polished, then «Наших калибровок...» came as the
    /// last piece and was polished ahead while I paused; the stop must not polish it a second time.
    @Test("at stop, words joined as text to a sentence over 100 characters reuse their polish ahead instead of polishing again")
    func stitchedReusesAhead() async throws {
        let long = String(repeating: "word ", count: 32) + "with the settings we came to as a result..."
        let recognizer = FakeRecognizer([long, "Of our calibrations..."])
        let polisher = EchoPolisher()
        let p = echoPipeline(recognizer, polisher)
        let audio = pieces(2)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == [long, "Of our calibrations..."])
        #expect(result.text == String(long.dropLast(3)) + " of our calibrations...")
    }

    /// Live case (s30): «…если всё будет нормально...» (108 characters) was polished ahead; the piece «То в пятницу
    /// можно выпускать.» came 0.1 s before the stop, so the paste waited 0.5 s for the whole sentence to be written
    /// again. A sentence over 100 characters is not written again while recording either: the stop may come any moment.
    @Test("while recording, words that go on with a sentence over 100 characters polished ahead are polished alone and joined to it as text")
    func pendingStitchedWhileRecording() async throws {
        let waiting = "Hello there, I wanted to say that the new shortcut works well and the recognition is fine today, but..."
        let recognizer = FakeRecognizer([waiting, "Then I stopped."])
        let polisher = EchoPolisher()
        let p = echoPipeline(recognizer, polisher)
        let audio = pieces(2)
        await feed(p, audio)
        await p.idle()
        #expect(await polisher.inputs == [waiting, "Then I stopped."])
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == [waiting, "Then I stopped."])
        #expect(result.text == "Hello there, I wanted to say that the new shortcut works well and the recognition is fine today, but then I stopped.")
        #expect(result.recognized == result.text)
    }

    @Test("at stop, a short sentence after one over 100 characters is polished on its own, as before 0.8.3")
    func shortAfterLongAtStop() async throws {
        let long = String(repeating: "word ", count: 25) + "and that is how the story ends."
        let recognizer = FakeRecognizer([long, "And send it."])
        let polisher = EchoPolisher()
        let p = echoPipeline(recognizer, polisher)
        let audio = pieces(1) + speech(1.5, word: 1)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(await polisher.inputs == [long, "And send it."])
        #expect(result.text == long + " And send it.")
    }

    @Test("a unit is not joined past ~300 characters: a long fragment after a short sentence is polished on its own")
    func joinedUnitIsCapped() async throws {
        let first = "So that is what we did with the plan."
        let fragment = "and then " + String(repeating: "word ", count: 52) + "until the end."
        let recognizer = FakeRecognizer([first, fragment])
        let polisher = ContextPolisher()
        let p = pipeline(recognizer, polisher)
        let audio = pieces(2)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(first.count + 1 + fragment.count > 300)
        #expect(await polisher.inputs == [first, fragment])
        #expect(result.text == "P(\(first)) P(\(fragment))")
    }
}

// User story (0.8.6): I finish a phrase and press ⌥W at once, while Mynah is still recognizing it — the last piece is
// being recognized, or the phrase has not become a piece yet. Its text is pasted all the same: the stop waits for the
// piece in flight and recognizes the rest after it. The log says, without the text, what was in flight at the stop,
// what each piece and the rest gave, and warns when the live bar heard words the rest did not give, so a lost phrase
// can be traced.

/// Holds the first recognition after `hold()` until `open()`: the piece is still being recognized when the stop comes;
/// the rest after it is recognized at once.
private actor HeldRecognizer {
    let inner: FakeRecognizer
    private var holding = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ inner: FakeRecognizer) { self.inner = inner }

    func transcribe(_ samples: [Float]) async throws -> String {
        if holding {
            holding = false
            await withCheckedContinuation { waiting.append($0) }
        }
        return try await inner.transcribe(samples)
    }

    func hold() { holding = true }

    func open() {
        holding = false
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

extension DictationPipelineTests {
    @Test("when ⌥W comes while the last piece is still being recognized, the stop waits for it and its text is pasted")
    func stopWhileLastPieceRecognized() async throws {
        let recognizer = HeldRecognizer(FakeRecognizer(["The first sentence is here.", "Start the print now."]))
        let polisher = FakePolisher()
        let p = DictationPipeline(transcribe: { try await recognizer.transcribe($0) },
                                  prepare: { TranscriptCleaner.clean($0) }, polish: { await polisher.polish($0) })
        let first = speech(2, word: 0) + silence(1)
        await feed(p, first)
        await recognizer.hold()
        // The second phrase, then the pause that closes it as a piece; ⌥W 0.1 s after the cut, its recognition held.
        let audio = first + speech(2, word: 1) + silence(0.8)
        p.append(Array(audio[first.count...]))
        let stop = Task { try await p.finish(audio) }
        try await Task.sleep(for: .milliseconds(100))  // the stop has started and waits for the piece
        await recognizer.open()
        let result = try await stop.value
        #expect(result.text == "P(The first sentence is here.) P(Start the print now.)")
        #expect(result.inFlightAtStop == 1)
        #expect(!result.lookAheadAtStop)
        #expect(result.pieceReports.map(\.words) == [5, 4])
        #expect(result.pieceReports.map(\.beforeStop) == [true, false])
        #expect(!result.fallback)
    }

    @Test("when ⌥W comes right after a phrase too short to close a piece, the phrase is recognized at stop as the rest")
    func stopRightAfterPhraseNotYetAPiece() async throws {
        let recognizer = FakeRecognizer(["The first sentence is here.", "The plastic is the same."])
        let polisher = FakePolisher()
        let p = pipeline(recognizer, polisher)
        // A 0.7 s pause closes the first piece; the last phrase (1.5 s) is followed by the stop after 0.05 s.
        let audio = speech(2, word: 0) + silence(0.7) + speech(1.5, word: 1) + silence(0.05)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.text == "P(The first sentence is here.) P(The plastic is the same.)")
        #expect(result.inFlightAtStop == 0)
        #expect(result.tailHeard)
        #expect(result.tailWords == 5)
        #expect(result.tailSeconds > 1.8 && result.tailSeconds < 2)
    }

    @Test("the stop's log line gives each piece's start, length, words and recognition time, and what was in flight, without the text")
    func stopDiagnostics() async throws {
        let recognizer = FakeRecognizer(["The first sentence is here.", "Then the second."])
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(2, word: 0) + silence(1) + speech(1.5, word: 1) + silence(0.05)
        await feed(p, audio)
        let result = try await p.finish(audio)
        let line = result.diagnostics(liveWordsAfterPieces: 3)
        #expect(line.hasPrefix("pieces: 0.0+2.3s 5 words "))
        #expect(line.contains("in flight at stop: 0 pieces"))
        #expect(line.contains(String(format: "rest %.1fs heard speech, 3 words", result.tailSeconds)))
        #expect(line.contains("live bar after the pieces: 3 words"))
        #expect(!line.contains("first") && !line.contains("second"))
        #expect(!line.contains("⚠️"))
    }

    @Test("when the live bar heard words after the pieces but the rest at stop gave none, the log warns that the phrase may be lost")
    func lostRestWarning() async throws {
        let recognizer = FakeRecognizer(["The first sentence is here."])  // hears nothing in the rest
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(2, word: 0) + silence(1) + speech(1.5, word: 1) + silence(0.05)
        await feed(p, audio)
        let result = try await p.finish(audio)
        #expect(result.tailWords == 0)
        #expect(result.diagnostics(liveWordsAfterPieces: 3).contains("⚠️ the live bar heard 3 words after the pieces, the rest gave 0"))
        #expect(!result.diagnostics(liveWordsAfterPieces: 0).contains("⚠️"))
    }

    @Test("the words the live bar heard after the pieces are counted from its text, the rest at stop not taken as a piece")
    func liveWordsAfterPieces() async throws {
        let recognizer = FakeRecognizer(["The first sentence is here.", "Then the second."])
        let p = pipeline(recognizer, FakePolisher())
        let audio = speech(2, word: 0) + silence(1) + speech(1.5, word: 1) + silence(0.05)
        await feed(p, audio)
        let result = try await p.finish(audio)
        let stream = "The first sentence is here then the second one"
        #expect(p.liveWordsAfterPieces(in: stream, restWords: result.tailWords) == 4)
    }
}
