// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Prompt lookup for the polish model (0.8.3): a polished text mostly repeats the transcript, and a sentence polished
/// again together with the fragment after it (rolling polish) repeats the model's earlier answer, so the tokens that
/// follow the answer's last tokens there are a good guess of what the model writes next. The engine evaluates the
/// guess in one step and keeps the tokens the model itself picks (greedy decoding), so the text is the model's own.
public enum DraftLookup {
    /// Up to `limit` tokens that follow the answer's last 3 tokens (else 2, else 1) where they first occur in `sources`
    /// (the transcript first, then the recent answers); a longer match in any source wins over a shorter one.
    public static func draft(after output: [Int32], in sources: [[Int32]], limit: Int) -> [Int32] {
        guard limit > 0 else { return [] }
        for n in stride(from: min(3, output.count), through: 1, by: -1) {
            let key = Array(output.suffix(n))
            for source in sources where source.count > n {
                for start in 0..<(source.count - n) where source[start..<(start + n)].elementsEqual(key) {
                    return Array(source[(start + n)...].prefix(limit))
                }
            }
        }
        return []
    }
}
