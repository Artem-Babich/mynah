// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A recognized text and the words the recognizer was unsure of (R58, 0.8.5).
public struct Recognition: Sendable, Equatable {
    public var text: String
    /// Words heard with a confidence below `WordConfidence.threshold`, as `PolishGuard.words` gives them (lower case,
    /// letters and digits), in order.
    public var uncertain: [String]

    public init(text: String, uncertain: [String] = []) {
        self.text = text
        self.uncertain = uncertain
    }
}

/// How sure the recognizer was of each word (tinyasr's "conf", Parakeet's token confidence), for polish (R58, 0.8.5):
/// the words below the threshold are marked «word[?]» in the text the model gets, and the prompt says what the mark
/// means. The marks exist only in that text: `PolishStep` takes them out of every answer and never returns them.
public enum WordConfidence {
    /// A word heard with a lower confidence is unsure (R58, 0.8.5). Measured on 235 synthetic phrases (ru, en): tinyasr
    /// marks 13% of the words, a quarter of them misheard (68% of the misheard words); Parakeet 6%, 44% (60%).
    public static let threshold = 0.8

    static let marker = "[?]"

    /// The text of `words` joined with spaces, and the words below `threshold`. A word without a confidence is sure.
    public static func recognition(_ words: [(text: String, conf: Double?)], threshold: Double = threshold) -> Recognition {
        let text = words.map(\.text).joined(separator: " ")
        let uncertain = words.filter { ($0.conf ?? 1) < threshold }.flatMap { PolishGuard.words($0.text).map(\.word) }
        return Recognition(text: text, uncertain: uncertain)
    }

    /// Words out of Parakeet's tokens (FluidAudio: a token that starts a word starts with a space): each as sure as its
    /// least sure token with a letter or digit (of any token for a word of punctuation only), as tinyasr counts.
    public static func words(fromTokens tokens: [(text: String, conf: Double)]) -> [(text: String, conf: Double?)] {
        var words: [(text: String, conf: Double?, letters: Bool)] = []
        for token in tokens {
            let letters = token.text.contains { $0.isLetter || $0.isNumber }
            if token.text.hasPrefix(" ") || words.isEmpty {
                let text = token.text.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { words.append((text, token.conf, letters)) }
                continue
            }
            let last = words.count - 1
            words[last].text += token.text
            if letters, !words[last].letters {
                words[last].conf = token.conf
                words[last].letters = true
            } else if letters || !words[last].letters {
                words[last].conf = min(words[last].conf ?? 1, token.conf)
            }
        }
        return words.map { ($0.text, $0.conf) }
    }

    /// `text` with «[?]» right after the letters of each word in `uncertain` (in any case), before its punctuation.
    public static func mark(_ text: String, uncertain: Set<String>) -> String {
        guard !uncertain.isEmpty else { return text }
        var result = text
        for word in PolishGuard.words(text).reversed() where uncertain.contains(word.word) {
            result.insert(contentsOf: marker, at: word.range.upperBound)
        }
        return result
    }

    /// A text marked by hand («бил[?]», scripts/polish-eval.tsv): the text without marks and the words marked.
    public static func parse(_ marked: String) -> (text: String, uncertain: Set<String>) {
        let words = PolishGuard.words(marked).filter { marked[$0.range.upperBound...].hasPrefix(marker) }
        return (strip(marked), Set(words.map(\.word)))
    }

    /// `text` without any mark: glued to a word or spaced, with spaces inside, full-width brackets.
    public static func strip(_ text: String) -> String {
        guard text.contains("?") || text.contains("？") else { return text }
        return text.replacingOccurrences(of: #"[ \t]*[\[［][ \t]*[?？][ \t]*[\]］]"#, with: "", options: .regularExpression)
    }
}
