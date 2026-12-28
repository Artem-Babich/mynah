// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.8.5, R58): I dictate «добавил себе новый шорткат», the recognizer hears «шорткот» and is not sure of
// it. The recognizer tells Mynah how sure it is of every word; polish gets the words it was unsure of marked
// («шорткот[?]») and the prompt says that such words were heard unsure: fix them from the meaning and the context
// when they are clearly wrong, and change every other word only as the instruction says. The marks are only for the
// model: they are never pasted, never shown in the bar, never saved in History — whatever the model answers, and
// also when polish is off, fails or is rejected. A recognizer that gives no confidence (Parakeet before this, an
// older tinyasr) works as before: nothing is marked.

import Accelerate
import Foundation
import Testing
@testable import MynahCore

@Suite("Word confidence from the recognizer")
struct WordConfidenceParseTests {
    @Test("tinyasr file pieces give the text and the words heard below the threshold, in lower case")
    func filePieces() {
        let pieces = [
            #"[{"text":"Добавил","start":0.1,"end":0.5,"conf":0.98},{"text":"новый","start":0.6,"end":0.9,"conf":0.95}]"#,
            #"[{"text":"Шорткот,","start":1.0,"end":1.4,"conf":0.21},{"text":"да.","start":1.5,"end":1.6,"conf":0.9}]"#,
        ]
        let r = TinyASRFileText.recognition(pieces, threshold: 0.5)
        #expect(r.text == "Добавил новый Шорткот, да.")
        #expect(r.text == TinyASRFileText.join(pieces))
        #expect(r.uncertain == ["шорткот"])
    }

    @Test("words without a confidence (an older library) are never unsure")
    func noConfidence() {
        let r = TinyASRFileText.recognition([#"[{"text":"шорткот","start":0,"end":1}]"#], threshold: 0.5)
        #expect(r.text == "шорткот")
        #expect(r.uncertain.isEmpty)
    }

    @Test("a word made of two (with a hyphen) counts both parts as unsure; a word of punctuation only marks nothing")
    func hyphenAndPunctuation() {
        let r = TinyASRFileText.recognition([#"[{"text":"пул-реквест","start":0,"end":1,"conf":0.1},{"text":"—","start":1,"end":1.1,"conf":0.1}]"#], threshold: 0.5)
        #expect(r.uncertain == ["пул", "реквест"])
    }

    @Test("Parakeet tokens (a word starts with a space) make words; a word is as sure as its least sure token with a letter")
    func parakeetTokens() {
        let words = WordConfidence.words(fromTokens: [
            (" Нов", 0.99), ("ый", 0.97), (" шорт", 0.9), ("кот", 0.4), (",", 0.2), (" да", 0.95), (" —", 0.3),
        ])
        #expect(words.map(\.text) == ["Новый", "шорткот,", "да", "—"])
        #expect(words.map(\.conf) == [0.97, 0.4, 0.95, 0.3])
        #expect(WordConfidence.recognition(words, threshold: 0.5).uncertain == ["шорткот"])
    }

    @Test("the default threshold is a probability between 0 and 1")
    func defaultThreshold() {
        #expect(WordConfidence.threshold > 0 && WordConfidence.threshold < 1)
    }
}

@Suite("Unsure words marked for polish")
struct WordConfidenceMarkTests {
    @Test("an unsure word gets [?] right after its letters, before its punctuation; case does not matter")
    func marks() {
        #expect(WordConfidence.mark("Новый Шорткот, решил проверить.", uncertain: ["шорткот"])
            == "Новый Шорткот[?], решил проверить.")
        #expect(WordConfidence.mark("next weak.", uncertain: ["weak"]) == "next weak[?].")
    }

    @Test("without unsure words the text is unchanged")
    func nothingToMark() {
        #expect(WordConfidence.mark("Новый шорткат.", uncertain: []) == "Новый шорткат.")
        #expect(WordConfidence.mark("Новый шорткат.", uncertain: ["кот"]) == "Новый шорткат.")
    }

    @Test("marks are taken out of any text: glued to a word, spaced, or full-width")
    func strips() {
        #expect(WordConfidence.strip("Новый шорткат[?], решил [?] проверить [ ? ].") == "Новый шорткат, решил проверить.")
        #expect(WordConfidence.strip("ok［?］") == "ok")
        #expect(!WordConfidence.strip("a[?]b [?]").contains("[?]"))
    }

    @Test("a text marked by hand (the eval file) gives back the text without marks and its unsure words")
    func parsesMarkedText() {
        let (text, uncertain) = WordConfidence.parse("у нас упал бил[?] на сервере после мержа[?].")
        #expect(text == "у нас упал бил на сервере после мержа.")
        #expect(uncertain == ["бил", "мержа"])
        #expect(WordConfidence.mark(text, uncertain: uncertain) == "у нас упал бил[?] на сервере после мержа[?].")
    }

    @Test("the prompt's frame says what [?] means: fix such words from the meaning when clearly wrong, others only by the instruction")
    func frameExplainsMarks() {
        #expect(PolishPrompt.frame.contains("[?]"))
        #expect(PolishPrompt.prefix.contains("[?]"))
        #expect(PolishPrompt.prefix(for: PolishStyle(instruction: "Be brief.", allowStyleChanges: true)).contains("[?]"))
    }
}

@Suite("Marks never reach the pasted text")
struct WordConfidencePolishStepTests {
    @Test("the model gets the unsure words marked; its answer is pasted without marks, even when it repeats them")
    func modelSeesMarks() async {
        let seen = Box()
        let r = await PolishStep.run("добавил себе новый шорткот", enabled: true, uncertain: ["шорткот"]) { text in
            seen.value = text
            return "Добавил себе новый шорткат[?]."
        }
        #expect(seen.value == "добавил себе новый шорткот[?]")
        #expect(r.outcome == .polished)
        #expect(r.text == "Добавил себе новый шорткат.")
    }

    @Test("off, failed, timed out, not ready or rejected: the recognized text without marks is pasted")
    func fallbacksHaveNoMarks() async {
        let text = "добавил себе новый шорткот"
        let off = await PolishStep.run(text, enabled: false, uncertain: ["шорткот"]) { _ in "x" }
        #expect(off.text == text)
        let failed = await PolishStep.run(text, enabled: true, uncertain: ["шорткот"]) { _ in throw CancellationError() }
        #expect(failed.text == text && failed.outcome == .failed)
        let notReady = await PolishStep.run(text, enabled: true, uncertain: ["шорткот"]) { _ in nil }
        #expect(notReady.text == text && notReady.outcome == .notReady)
        let rejected = await PolishStep.run(text, enabled: true, uncertain: ["шорткот"]) { _ in "Конечно! Вот ваш текст." }
        #expect(rejected.text == text && rejected.outcome == .rejected)
        let slow = await PolishStep.run(text, enabled: true, timeout: .milliseconds(50), uncertain: ["шорткот"]) { _ in
            try await Task.sleep(for: .seconds(5))
            return "x"
        }
        #expect(slow.text == text && slow.outcome == .timedOut)
    }

    @Test("with an own instruction (relaxed guard) the answer is pasted without marks too")
    func restyledHasNoMarks() async {
        let r = await PolishStep.run("добавил себе новый шорткот", enabled: true, allowStyleChanges: true,
                                     uncertain: ["шорткот"]) { _ in "Добавил новый шорткат [?]." }
        #expect(r.outcome == .polished)
        #expect(!r.text.contains("[?]") && !r.text.contains("?"))
    }

    @Test("without unsure words the model gets the text exactly as before")
    func noMarks() async {
        let seen = Box()
        _ = await PolishStep.run("next weak", enabled: true) { text in
            seen.value = text
            return "Next week."
        }
        #expect(seen.value == "next weak")
    }
}

private final class Box: @unchecked Sendable { var value = "" }

// MARK: pipeline

private let rate = 16_000

private func tone(_ seconds: Double, step: Float, amplitude: Float) -> [Float] {
    let count = Int(seconds * Double(rate))
    guard count > 0 else { return [] }
    return vDSP.multiply(amplitude, vForce.sin(vDSP.multiply(step, (0..<count).map(Float.init))))
}

/// Hears every call as the next of `results`.
private actor ScriptedRecognizer {
    var results: [Recognition]
    init(_ results: [Recognition]) { self.results = results }
    func recognize(_ samples: [Float]) -> Recognition { results.isEmpty ? Recognition(text: "", uncertain: []) : results.removeFirst() }
}

private actor MarkPolisher {
    var calls: [(text: String, uncertain: Set<String>)] = []
    func polish(_ text: String, _ uncertain: Set<String>) -> (text: String, outcome: PolishOutcome) {
        calls.append((text, uncertain))
        return (text, .rejected)  // as PolishStep returns a rejected answer: the recognized text
    }
}

@MainActor
@Suite("Unsure words go from the recognizer to polish", .serialized)
struct WordConfidencePipelineTests {
    @Test("the words a piece was heard unsure of reach polish of that dictation; the result has no marks")
    func reachesPolish() async throws {
        let recognizer = ScriptedRecognizer([
            Recognition(text: "Я обновился.", uncertain: []),
            Recognition(text: "Новый шорткот решил проверить.", uncertain: ["шорткот"]),
        ])
        let polisher = MarkPolisher()
        let p = DictationPipeline(
            recognize: { await recognizer.recognize($0) }, prepare: { TranscriptCleaner.clean($0) },
            markedPolish: { text, _, uncertain in await polisher.polish(text, uncertain) })
        let audio = tone(2, step: 0.05, amplitude: 0.3) + tone(1, step: 1.3, amplitude: 0.0008) + tone(2, step: 0.1, amplitude: 0.3)
        for start in stride(from: 0, to: audio.count, by: 1_600) {
            p.append(Array(audio[start..<min(start + 1_600, audio.count)]))
            await p.idle()
        }
        let result = try await p.finish(audio)
        let calls = await polisher.calls
        #expect(calls.map(\.text).last?.contains("шорткот") == true)
        #expect(calls.last?.uncertain.contains("шорткот") == true)
        #expect(!result.text.contains("[?]") && !result.recognized.contains("[?]"))
        #expect(result.text.contains("шорткот"))
    }

    @Test("a recognizer without confidences polishes with no unsure words (the old transcribe API)")
    func oldAPI() async throws {
        let polisher = MarkPolisher()
        let p = DictationPipeline(transcribe: { _ in "Новый шорткот." }, prepare: { TranscriptCleaner.clean($0) },
                                  contextualPolish: { text, _ in await polisher.polish(text, []) })
        let audio = tone(2, step: 0.05, amplitude: 0.3)
        p.append(audio)
        _ = try await p.finish(audio)
        #expect(await polisher.calls.map(\.text) == ["Новый шорткот."])
    }
}

@Suite("Primary language with confidences")
struct WordConfidencePrimaryLanguageTests {
    @Test("the second language's recognition, unsure words included, wins when the primary one heard almost nothing")
    func secondaryWins() async throws {
        let r = try await PrimaryLanguage.recognize(seconds: 6, primary: "ru", secondary: "en", text: \Recognition.text) { code in
            code == "ru" ? Recognition(text: "э", uncertain: ["э"]) : Recognition(text: "please send the report buy tomorrow", uncertain: ["buy"])
        }
        #expect(r.uncertain == ["buy"])
    }
}
