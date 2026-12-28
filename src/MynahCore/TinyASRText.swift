// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// tinyasr returns UTF-8 JSON; these turn it into display / paste text (R21, R50). `conf`: how sure the recognizer
/// was of the word, 0…1 (vendor/tinyasr/PATCHES.md; nil from an older library).
private struct Word: Decodable {
    let text: String
    let conf: Double?
}

private struct Event: Decodable {
    let type: String
    let words: [Word]?
    let open: [Word]?
    let tail: [Word]?
}

/// Live preview from `tinyasr_session_push` events: final words, then the current partial ones.
public struct TinyASRLiveText: Sendable {
    private var committed: [String] = []
    private var partial: [String] = []

    public init() {}

    public var text: String { (committed + partial).joined(separator: " ") }

    /// One push/finish result: a JSON array of events. Unreadable output is ignored.
    public mutating func apply(_ json: String) {
        guard let events = try? JSONDecoder().decode([Event].self, from: Data(json.utf8)) else { return }
        for event in events {
            switch event.type {
            case "commit": committed += (event.words ?? []).map(\.text)
            case "partial": partial = ((event.open ?? []) + (event.tail ?? [])).map(\.text)
            default: break  // language, eou: no text
            }
        }
    }
}

/// Final text from the full-context pass: each `tinyasr_file_next` piece is a JSON array of words.
public enum TinyASRFileText {
    public static func join(_ pieces: [String]) -> String { recognition(pieces).text }

    /// The text and the words heard below `threshold` (R58, 0.8.5).
    public static func recognition(_ pieces: [String], threshold: Double = WordConfidence.threshold) -> Recognition {
        let words = pieces.flatMap { piece in (try? JSONDecoder().decode([Word].self, from: Data(piece.utf8))) ?? [] }
        return WordConfidence.recognition(words.map { ($0.text, $0.conf) }, threshold: threshold)
    }
}
