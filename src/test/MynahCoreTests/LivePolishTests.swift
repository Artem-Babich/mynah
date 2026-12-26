// SPDX-License-Identifier: GPL-3.0-or-later
// User story (2026-12-26): recognition streams — while I speak, the live bar (R21) shows the text and the
// recognizer keeps rethinking what it heard, sometimes rewriting earlier words. With «Text polish» on, polish
// works the same way: every couple of seconds it polishes everything recognized so far and the bar shows the
// polished version, followed at once by the words recognized since. Only one pass runs at a time and the newest
// text wins; a result the recognizer has meanwhile rewritten is not shown. When I stop, the final text is
// polished before pasting as before — and if it is exactly the text the last pass polished, that result is used
// without running the model again. A small indicator in the bar shows while a polish pass is running. (R58, R21)
import Foundation
import Testing
@testable import MynahCore

@Suite("Live polish: what the bar shows")
struct LivePolishDisplayTests {
    @Test("when the recognized text is the text that was polished, the bar shows the polished text")
    func same() {
        #expect(LivePolish.display(current: "ну я думаю что мы можем", input: "ну я думаю что мы можем",
                                   polished: "Я думаю, что мы можем.") == "Я думаю, что мы можем.")
    }

    @Test("words recognized after the polished part follow it at once; the polished part's final period goes")
    func newWords() {
        #expect(LivePolish.display(current: "ну я думаю что мы можем завтра встретиться",
                                   input: "ну я думаю что мы можем", polished: "Я думаю, что мы можем.")
                == "Я думаю, что мы можем завтра встретиться")
    }

    @Test("when the recognizer rewrote the last words, the polished text is kept up to the rewrite")
    func rewrittenEnd() {
        #expect(LivePolish.display(current: "я думаю что вы можете прийти", input: "я думаю что мы можем",
                                   polished: "Я думаю, что мы можем.") == "Я думаю, что вы можете прийти")
    }

    @Test("when the recognizer rewrote the beginning, the stale polished text is not shown")
    func rewrittenStart() {
        #expect(LivePolish.display(current: "мы думаем что мы можем", input: "я думаю что мы можем",
                                   polished: "Я думаю, что мы можем.") == "мы думаем что мы можем")
    }

    @Test("a misheard word the polish fixed stays fixed while new words arrive")
    func fixKept() {
        #expect(LivePolish.display(current: "я хочу кофе с малаком и сахаром", input: "я хочу кофе с малаком",
                                   polished: "Я хочу кофе с молоком.") == "Я хочу кофе с молоком и сахаром")
    }
}

@Suite("Live polish: passes while dictating")
@MainActor
struct LivePolishLoopTests {
    /// A fake model: records what it was asked, how many passes ran at once, and answers after `delay`.
    final class Model: @unchecked Sendable {
        private let lock = NSLock()
        private var running = 0
        private(set) var inputs: [String] = []
        private(set) var starts: [Date] = []
        private(set) var maxRunning = 0
        private(set) var cancelled = 0
        let delay: Duration
        let answer: @Sendable (String) -> String?

        init(delay: Duration = .milliseconds(60), answer: @escaping @Sendable (String) -> String? = Model.capitalize) {
            self.delay = delay
            self.answer = answer
        }

        static let capitalize: @Sendable (String) -> String? = { $0.prefix(1).uppercased() + $0.dropFirst() + "." }

        var calls: Int { lock.withLock { inputs.count } }

        func polish(_ text: String) async throws -> String? {
            lock.withLock {
                inputs.append(text)
                starts.append(Date())
                running += 1
                maxRunning = max(maxRunning, running)
            }
            defer { lock.withLock { running -= 1 } }
            do {
                try await Task.sleep(for: delay)
            } catch {
                lock.withLock { cancelled += 1 }
                throw error
            }
            return answer(text)
        }
    }

    final class Bar {
        var shown: [String] = []
        var busy: [Bool] = []
    }

    private func loop(_ model: Model, _ bar: Bar, interval: Duration = .milliseconds(150)) -> LivePolishLoop {
        LivePolishLoop(interval: interval, polish: { try await model.polish($0) },
                       show: { bar.shown.append($0) }, busy: { bar.busy.append($0) })
    }

    private func settle(_ duration: Duration = .milliseconds(500)) async {
        try? await Task.sleep(for: duration)
    }

    @Test("new recognized text is shown at once, and its polished version replaces it when the pass is done")
    func firstPass() async {
        let model = Model(), bar = Bar()
        let live = loop(model, bar)
        live.update("я думаю что мы можем")
        #expect(bar.shown == ["я думаю что мы можем"])
        await settle()
        #expect(model.inputs == ["я думаю что мы можем"])
        #expect(bar.shown.last == "Я думаю что мы можем.")
    }

    @Test("only one pass runs at a time; text that arrives meanwhile waits and only the newest is polished next")
    func onePassNewestWins() async {
        let model = Model(delay: .milliseconds(120)), bar = Bar()
        let live = loop(model, bar, interval: .milliseconds(50))
        live.update("one")
        try? await Task.sleep(for: .milliseconds(20))
        live.update("one two")
        live.update("one two three")
        await settle(.milliseconds(600))
        #expect(model.maxRunning == 1)
        #expect(model.inputs == ["one", "one two three"])
        #expect(bar.shown.last == "One two three.")
    }

    @Test("passes start at least the interval apart, even when the recognizer updates more often")
    func interval() async {
        let model = Model(delay: .milliseconds(10)), bar = Bar()
        let live = loop(model, bar, interval: .milliseconds(200))
        for i in 1...12 {
            live.update(Array(repeating: "word", count: i).joined(separator: " "))
            try? await Task.sleep(for: .milliseconds(50))
        }
        await settle()
        #expect(model.calls >= 2)
        for (a, b) in zip(model.starts, model.starts.dropFirst()) {
            #expect(b.timeIntervalSince(a) >= 0.19)
        }
        #expect(model.inputs.last == Array(repeating: "word", count: 12).joined(separator: " "))
    }

    @Test("text that stops changing is still polished once the interval has passed, without a new update")
    func lastTextPolished() async {
        let model = Model(delay: .milliseconds(10)), bar = Bar()
        let live = loop(model, bar, interval: .milliseconds(200))
        live.update("first words")
        try? await Task.sleep(for: .milliseconds(50))
        live.update("first words and more")
        await settle(.milliseconds(600))
        #expect(model.inputs == ["first words", "first words and more"])
        #expect(bar.shown.last == "First words and more.")
    }

    @Test("text that did not change is not polished again")
    func unchanged() async {
        let model = Model(delay: .milliseconds(10)), bar = Bar()
        let live = loop(model, bar, interval: .milliseconds(50))
        live.update("same text")
        await settle(.milliseconds(200))
        live.update("same text")
        await settle(.milliseconds(200))
        #expect(model.inputs == ["same text"])
    }

    @Test("after stop the running pass is cancelled, its result is not shown and no new pass starts")
    func stop() async {
        let model = Model(delay: .milliseconds(300)), bar = Bar()
        let live = loop(model, bar, interval: .milliseconds(50))
        live.update("some words")
        try? await Task.sleep(for: .milliseconds(50))
        live.stop()
        live.update("some words and more")
        await settle(.milliseconds(500))
        #expect(model.inputs == ["some words"])
        #expect(model.cancelled == 1)
        #expect(!bar.shown.contains("Some words."))
        #expect(bar.busy.last == false)
    }

    @Test("the polish indicator is on exactly while a pass runs")
    func busyIndicator() async {
        let model = Model(delay: .milliseconds(100)), bar = Bar()
        let live = loop(model, bar)
        live.update("hello there")
        #expect(bar.busy == [true])
        await settle()
        #expect(bar.busy == [true, false])
    }

    @Test("a result the guard rejects is not shown: the bar keeps the recognized text")
    func rejected() async {
        let model = Model(answer: { _ in "Paris" }), bar = Bar()
        let live = loop(model, bar)
        live.update("what is the capital of france")
        await settle()
        #expect(bar.shown.last == "what is the capital of france")
        #expect(!bar.shown.contains("Paris"))
    }

    @Test("the Dictionary's terms are kept in live passes too")
    func protectedTerms() async {
        let model = Model(answer: { _ in "Запусти билд в гитхабе." }), bar = Bar()
        let live = LivePolishLoop(interval: .milliseconds(50), protected: ["гитлабе"],
                                  polish: { try await model.polish($0) }, show: { bar.shown.append($0) })
        live.update("запусти билд в гитлабе")
        await settle()
        #expect(bar.shown.last == "запусти билд в гитлабе")
    }

    @Test("a final text equal to the last polished text reuses that result, without asking the model again")
    func reuse() async {
        let model = Model(), bar = Bar()
        let live = loop(model, bar)
        live.update("я думаю что мы можем")
        await settle()
        live.stop()
        #expect(live.reuse(for: "я думаю что мы можем")?.text == "Я думаю что мы можем.")
        #expect(live.reuse(for: "я думаю что мы можем")?.outcome == .polished)
        #expect(live.reuse(for: "я думаю что мы можем завтра") == nil)
        #expect(model.calls == 1)
    }

    @Test("a final text equal to a text the guard rejected reuses the rejection: the recognized text is pasted")
    func reuseRejected() async {
        let model = Model(answer: { _ in "Paris" }), bar = Bar()
        let live = loop(model, bar)
        live.update("what is the capital of france")
        await settle()
        #expect(live.reuse(for: "what is the capital of france")?.text == "what is the capital of france")
        #expect(live.reuse(for: "what is the capital of france")?.outcome == .rejected)
    }

    @Test("a pass that failed is not reused: the final text is polished again")
    func noReuseAfterFailure() async {
        struct Boom: Error {}
        let bar = Bar()
        let live = LivePolishLoop(interval: .milliseconds(50), polish: { _ in throw Boom() },
                                  show: { bar.shown.append($0) })
        live.update("hello there")
        await settle(.milliseconds(200))
        #expect(live.reuse(for: "hello there") == nil)
        #expect(bar.shown.last == "hello there")
    }
}

@Suite("Live bar: activity indicators")
struct BarIndicatorTests {
    @Test("the bar's two indicators — recognition running, polish running — are named for VoiceOver in both languages")
    func names() {
        #expect(L.t(.barRecognizing, .en) == "Recognizing speech")
        #expect(L.t(.barRecognizing, .ru) == "Идёт распознавание")
        #expect(L.t(.barPolishing, .en) == "Polishing text")
        #expect(L.t(.barPolishing, .ru) == "Идёт полировка")
    }
}
