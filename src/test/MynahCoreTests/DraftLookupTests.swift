// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.8.3, rolling polish): a fragment that goes on with the sentence before it is polished together with
// that sentence, so the model writes the sentence again. That must not slow the paste: a polished text mostly
// repeats the transcript and the model's recent answers, so the polish engine guesses the next tokens from them
// (prompt lookup) and checks the whole guess in one step, keeping the tokens the model agrees with. These tests are
// the guess: the tokens after the place where the answer's last tokens occur.

import Testing
@testable import MynahCore

@Suite("Polish speed: guessing the next tokens from the transcript (0.8.3)")
struct DraftLookupTests {
    @Test("the guess is what follows the answer's last tokens in the transcript")
    func continuesTranscript() {
        #expect(DraftLookup.draft(after: [9, 2, 3], in: [[1, 2, 3, 4, 5, 6]], limit: 3) == [4, 5, 6])
    }

    @Test("a longer match wins over a shorter one")
    func longerMatch() {
        // [2] alone first occurs before 9; the last two tokens [1, 2] occur before 4.
        #expect(DraftLookup.draft(after: [1, 2], in: [[2, 9, 1, 2, 4]], limit: 2) == [4])
    }

    @Test("the model's recent answers are guessed from too: a sentence polished before is written again as it was")
    func recentAnswers() {
        #expect(DraftLookup.draft(after: [5, 7, 8], in: [[1, 2, 3], [7, 8, 9, 10]], limit: 4) == [9, 10])
    }

    @Test("a match of three tokens in a later source wins over a match of one token in the transcript")
    func longerMatchInLaterSource() {
        #expect(DraftLookup.draft(after: [6, 7, 8], in: [[8, 1], [6, 7, 8, 2]], limit: 1) == [2])
    }

    @Test("no match, no answer yet or no room: no guess")
    func nothing() {
        #expect(DraftLookup.draft(after: [42], in: [[1, 2, 3]], limit: 4).isEmpty)
        #expect(DraftLookup.draft(after: [], in: [[1, 2, 3]], limit: 4).isEmpty)
        #expect(DraftLookup.draft(after: [1], in: [[1, 2, 3]], limit: 0).isEmpty)
        #expect(DraftLookup.draft(after: [3], in: [[1, 2, 3]], limit: 4).isEmpty)  // nothing follows
    }

    @Test("the guess is cut at the limit")
    func limit() {
        #expect(DraftLookup.draft(after: [1], in: [[1, 2, 3, 4, 5]], limit: 2) == [2, 3])
    }
}
