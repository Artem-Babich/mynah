// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The text the user recently dictated into the same window (R60, 0.7.6), given to the polish model only so that it
/// understands words, names and terms; never corrected, repeated or pasted (`PolishGuard` rejects an answer that
/// copies it).
public struct PolishContext: Equatable, Sendable {
    /// Where the dictations came from: the same window, the same app (no recent dictation into this window), nothing.
    public enum Source: String, Sendable { case window, app, none }

    public let text: String
    /// How many dictations the text comes from (the oldest may be cut).
    public let dictations: Int
    public let source: Source

    public static let none = PolishContext(text: "", dictations: 0, source: .none)
    public static let maxAge: TimeInterval = 15 * 60
    public static let maxDictations = 3
    /// ~150–250 tokens: evaluated once per dictation, when recording starts.
    public static let maxChars = 600

    /// `history`: newest first (`HistoryStore.entries`). `bundleID`, `windowTitle`: the app and window focused when
    /// the recording started.
    public static func pick(from history: [HistoryEntry], bundleID: String?, windowTitle: String?, now: Date) -> PolishContext {
        guard let bundleID else { return .none }
        let recent = history.filter {
            $0.appBundleID == bundleID && now.timeIntervalSince($0.date) <= maxAge && !$0.text.isEmpty
        }
        let sameWindow = windowTitle.map { title in recent.filter { $0.windowTitle == title } } ?? []
        let (entries, source): ([HistoryEntry], Source) = !sameWindow.isEmpty ? (sameWindow, .window)
            : !recent.isEmpty ? (recent, .app) : ([], .none)
        guard source != .none else { return .none }
        let newest = entries.sorted { $0.date > $1.date }.prefix(maxDictations)
        // Newest first: whole dictations while they fit, then the end of the next one, cut at a sentence boundary.
        var parts: [String] = []
        var length = 0
        for entry in newest {
            let text = entry.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let room = maxChars - length - (parts.isEmpty ? 0 : 1)
            if text.count <= room {
                parts.append(text)
                length += text.count + (parts.count > 1 ? 1 : 0)
                continue
            }
            let tail = parts.isEmpty ? Self.tail(of: text, fitting: room) : Self.sentenceTail(of: text, fitting: room)
            if !tail.isEmpty { parts.append(tail) }
            break
        }
        guard !parts.isEmpty else { return .none }
        return PolishContext(text: parts.reversed().joined(separator: " "), dictations: parts.count, source: source)
    }

    /// The last whole sentences of `text` that fit in `room` characters ("" when even the last one does not).
    static func sentenceTail(of text: String, fitting room: Int) -> String {
        var kept: [String] = []
        var length = -1
        for sentence in DictationPipeline.sentences(text).reversed() {
            guard length + 1 + sentence.count <= room else { break }
            kept.append(sentence)
            length += 1 + sentence.count
        }
        return kept.reversed().joined(separator: " ")
    }

    /// The newest dictation alone is longer than the limit: its last sentences, or its end cut at a word boundary when
    /// even its last sentence is longer.
    private static func tail(of text: String, fitting room: Int) -> String {
        let sentences = sentenceTail(of: text, fitting: room)
        if !sentences.isEmpty { return sentences }
        let end = String(text.suffix(room))
        guard let space = end.firstIndex(of: " ") else { return end }
        return String(end[end.index(after: space)...])
    }

    /// For the log: never the text itself.
    public var logDescription: String { "context \(source.rawValue), \(dictations) dictations, \(text.count) chars" }
}

/// The context of one recording (R60): its evaluation starts when recording starts; a stop that comes before it
/// finished drops the context (the caller cancels the evaluation), so a short dictation is pasted without waiting.
public final class PolishContextGate: @unchecked Sendable {
    private let lock = NSLock()
    private let text: String
    private var isReady = false
    private var dropped = false

    public init(context: String) { text = context }

    /// The evaluation finished.
    public func ready() { lock.withLock { isReady = true } }

    /// Recording stopped. True when the context was not evaluated yet: it is dropped and the evaluation should be
    /// cancelled.
    public func recordingStopped() -> Bool {
        lock.withLock {
            guard !text.isEmpty, !isReady else { return false }
            dropped = true
            return true
        }
    }

    /// The context for the next pass: "" once dropped.
    public var context: String { lock.withLock { dropped ? "" : text } }
}
