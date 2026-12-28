// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The live bar's text while polish runs during dictation (R58, R21).
public enum LivePolish {
    /// The polished text of `input` as far as the recognizer's `current` text still has `input`'s words, then the
    /// rest of `current` as recognized. The recognizer may rewrite earlier words: the polished text is kept only up to
    /// the first rewritten word, and not at all when the rewrite reaches the beginning.
    public static func display(current: String, input: String, polished: String) -> String {
        guard let path = PolishGuard.alignment(original: input, polished: polished, protected: []) else { return current }
        return display(current: current, input: input, polished: polished, path: path)
    }

    /// With «Allow style changes» (2026-12-26) the polished text cannot be matched word by word, so it is shown whole,
    /// followed by the words recognized after the polished input. A rewrite inside the polished part is shown on the
    /// next pass; a rewrite of the first word shows the recognized text.
    public static func displayRestyled(current: String, input: String, polished: String) -> String {
        var result = polished.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = PolishGuard.words(current), was = PolishGuard.words(input)
        guard let first = now.first, let start = was.first, first.word == start.word else { return current }
        guard now.count > was.count else { return result }
        if result.hasSuffix("."), !result.hasSuffix("..") { result.removeLast() }
        return result + " " + current[now[was.count].range.lowerBound...]
    }

    static func display(current: String, input: String, polished: String, path: [(heard: Int, said: Int)]) -> String {
        let result = polished.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = PolishGuard.words(current), was = PolishGuard.words(input)
        var common = 0
        while common < min(now.count, was.count), now[common].word == was[common].word { common += 1 }
        guard let cut = path.last(where: { $0.heard <= common }), cut.heard > 0 else { return current }
        let said = PolishGuard.words(result)
        var head = cut.said < said.count ? String(result[..<said[cut.said].range.lowerBound]) : result
        head = head.trimmingCharacters(in: .whitespaces)
        guard cut.heard < now.count else { return head }
        // The model ended the sentence where the recognized text ended; more words follow now.
        if head.hasSuffix("."), !head.hasSuffix("..") { head.removeLast() }
        return head + " " + current[now[cut.heard].range.lowerBound...]
    }
}

/// Polishes the recognized text again and again while dictating (R58): one pass at a time, at most one start per
/// `interval`, always over the newest whole text (the recognizer may have rewritten earlier words). `show` gets the
/// bar's text on every update and after every pass; `busy` is true while a pass runs (the bar's polish indicator).
@MainActor
public final class LivePolishLoop {
    private struct Pass {
        let input: String
        let text: String
        let outcome: PolishOutcome
        let path: [(heard: Int, said: Int)]?
    }

    private let interval: Duration
    private let timeout: Duration
    private let protected: [String]
    private let allowStyleChanges: Bool
    private let context: String
    private let dictation: () -> String
    private let polish: @Sendable (String, String) async throws -> String?
    private let show: (String) -> Void
    private let busy: (Bool) -> Void
    private var latest = ""
    private var done: Pass?
    private var running: Task<Void, Never>?
    private var lastStart: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private var stopped = false

    /// `protected`: the Dictionary's terms (R31), kept as they are. `allowStyleChanges`: the restyled guard and display.
    /// `context`: the earlier text in the same window the model is given (R60), for the guard.
    public convenience init(interval: Duration = .seconds(2), timeout: Duration = PolishStep.defaultTimeout,
                            protected: [String] = [], allowStyleChanges: Bool = false, context: String = "",
                            polish: @escaping @Sendable (String) async throws -> String?,
                            show: @escaping (String) -> Void, busy: @escaping (Bool) -> Void = { _ in }) {
        self.init(interval: interval, timeout: timeout, protected: protected, allowStyleChanges: allowStyleChanges,
                  context: context, dictation: { "" }, polish: { text, _ in try await polish(text) }, show: show, busy: busy)
    }

    /// `dictation` (0.8.3): this dictation's text polished so far, read when a pass starts; `polish` gets it with the
    /// text, and the guard rejects a pass that copies it.
    public init(interval: Duration = .seconds(2), timeout: Duration = PolishStep.defaultTimeout, protected: [String] = [],
                allowStyleChanges: Bool = false, context: String = "", dictation: @escaping () -> String,
                polish: @escaping @Sendable (String, String) async throws -> String?,
                show: @escaping (String) -> Void, busy: @escaping (Bool) -> Void = { _ in }) {
        self.interval = interval
        self.timeout = timeout
        self.protected = protected
        self.allowStyleChanges = allowStyleChanges
        self.context = context
        self.dictation = dictation
        self.polish = polish
        self.show = show
        self.busy = busy
    }

    /// The recognizer's whole current text (after the cleanup and the Dictionary, like the final text).
    public func update(_ text: String) {
        guard !stopped else { return }
        latest = text
        show(display())
        schedule()
    }

    /// Recording ended: the running pass is cancelled (the final polish needs the model) and nothing more is shown.
    public func stop() {
        stopped = true
        timer?.cancel()
        timer = nil
        if let running {
            running.cancel()
            self.running = nil
            busy(false)
        }
    }

    /// The last pass's result when it polished exactly `text`; failures are not reused (the final step tries again).
    public func reuse(for text: String) -> (text: String, outcome: PolishOutcome)? {
        guard let done, done.input == text, done.outcome == .polished || done.outcome == .rejected else { return nil }
        return (done.text, done.outcome)
    }

    private func display() -> String {
        guard let done, done.outcome == .polished else { return latest }
        if allowStyleChanges { return LivePolish.displayRestyled(current: latest, input: done.input, polished: done.text) }
        guard let path = done.path else { return latest }
        return LivePolish.display(current: latest, input: done.input, polished: done.text, path: path)
    }

    private func schedule() {
        guard !stopped, running == nil, timer == nil, !latest.isEmpty, latest != done?.input else { return }
        if let lastStart, ContinuousClock.now < lastStart + interval {
            let due = lastStart + interval
            timer = Task { [weak self] in
                try? await Task.sleep(until: due, clock: .continuous)
                guard !Task.isCancelled, let self else { return }
                self.timer = nil
                self.schedule()
            }
            return
        }
        start()
    }

    private func start() {
        let input = latest
        lastStart = .now
        busy(true)
        let (polish, timeout, protected, allowStyleChanges, context) = (polish, timeout, protected, allowStyleChanges, context)
        let dictation = dictation()
        running = Task { [weak self] in
            let result = await PolishStep.run(input, enabled: true, timeout: timeout, protected: protected,
                                              allowStyleChanges: allowStyleChanges, context: context, dictation: dictation) {
                try await polish($0, dictation)
            }
            guard !Task.isCancelled else { return }
            self?.finish(input, result, dictation: dictation)
        }
    }

    private func finish(_ input: String, _ result: (text: String, outcome: PolishOutcome), dictation: String) {
        running = nil
        busy(false)
        guard !stopped else { return }
        let path = result.outcome == .polished && !allowStyleChanges
            ? PolishGuard.alignment(original: input, polished: result.text, protected: protected,
                                    context: PolishGuard.words(context + " " + dictation).map(\.word)) : nil
        done = Pass(input: input, text: result.text, outcome: result.outcome, path: path)
        show(display())
        schedule()
    }
}
