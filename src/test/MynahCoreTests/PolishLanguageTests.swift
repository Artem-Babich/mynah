// SPDX-License-Identifier: GPL-3.0-or-later
// User story (2026-12-28, 0.8.1): I dictate in Russian with English terms in it («У нас есть кнопка Initialize
// Chunks»), and with my own polish instruction. Polish never changes the language: when the model translates a
// sentence (here into English, or an English one into Russian), that answer is thrown away and the recognized text
// is pasted. English terms inside a Russian sentence stay as they are and do not trip it («если это emotion
// transfer»), and a misheard word may still become a term of the earlier text in the other alphabet
// («дабформера» → "Dubformer", R60). The log says when polish was rejected for changing the language, never the text.

import Testing
@testable import MynahCore

@Suite("Polish keeps the language of each sentence")
struct PolishLanguageTests {
    /// A long Russian dictation: one translated sentence does not change the main alphabet of the whole text.
    let heard = "У нас есть кнопка Initialize Chunks. Она делает следующее. Она пересчитывает куски, если сменился "
        + "голос, и пишет об этом в лог, а потом мы смотрим, что получилось и что надо поправить."

    @Test("a Russian sentence translated into English is rejected, with my own instruction too")
    func russianToEnglishRejected() {
        let translated = heard.replacingOccurrences(of: "У нас есть кнопка", with: "We have a button")
        for restyle in [true, false] {
            #expect(PolishGuard.accept(original: heard, polished: translated, protected: [], allowStyleChanges: restyle,
                                       context: "") == nil)
        }
    }

    @Test("an English sentence translated into Russian is rejected")
    func englishToRussianRejected() {
        let english = "Please send me the report tomorrow. I will read it in the morning and call you after lunch, "
            + "so we can talk about the next steps."
        let translated = english.replacingOccurrences(of: "Please send me the report tomorrow.",
                                                      with: "Пришли мне отчёт завтра.")
        #expect(PolishGuard.accept(original: english, polished: translated, protected: [], allowStyleChanges: true,
                                   context: "") == nil)
    }

    @Test("English terms inside a Russian sentence with fixed punctuation pass")
    func termsInsideRussianPass() {
        let original = "а если это emotion transfer то надо проверить голос"
        let polished = "А если это emotion transfer, то надо проверить голос."
        for restyle in [true, false] {
            #expect(PolishGuard.accept(original: original, polished: polished, protected: [], allowStyleChanges: restyle,
                                       context: "") == polished)
        }
    }

    @Test("a misheard word may still become a term of the earlier text in the other alphabet")
    func contextTermAcrossAlphabetsPasses() {
        let context = "Созвон с Кириллом из Dubformer в пятницу."
        let polished = "Напиши Кириллу из Dubformer."
        for restyle in [true, false] {
            #expect(PolishGuard.accept(original: "напиши кириллу из дабформера", polished: polished, protected: [],
                                       allowStyleChanges: restyle, context: context) == polished)
        }
        #expect(!PolishGuard.languageChanged(original: "напиши кириллу из дабформера", polished: polished))
    }

    @Test("a short sentence translated as a whole is rejected too")
    func shortSentenceRejected() {
        #expect(PolishGuard.languageChanged(original: "спасибо", polished: "Thank you."))
        #expect(PolishGuard.languageChanged(original: "Спасибо.", polished: "Thanks."))
    }

    @Test("the polish step tells when it rejected an answer for changing the language, and only then")
    func reportsLanguageChange() async {
        let seen = Counter()
        let rejected = await PolishStep.run(heard, enabled: true, allowStyleChanges: true,
                                            onLanguageChange: { seen.add() }) { _ in
            self.heard.replacingOccurrences(of: "У нас есть кнопка", with: "We have a button")
        }
        #expect(rejected.outcome == .rejected)
        #expect(rejected.text == heard)
        #expect(seen.value == 1)
        let other = await PolishStep.run("ну я думаю что да", enabled: true, onLanguageChange: { seen.add() }) { _ in
            "Конечно! Вот ответ на ваш вопрос, я с радостью помогу."
        }
        #expect(other.outcome == .rejected)
        #expect(seen.value == 1)  // rejected for another reason: not reported as a language change
    }

    @Test("the instruction frame tells the model to keep the language of every sentence")
    func frameSaysKeepLanguage() {
        #expect(PolishPrompt.prefix.contains("Keep every sentence in the language it was said in"))
        #expect(PolishPrompt.prefix(for: PolishStyle(instruction: "Пиши кратко.", allowStyleChanges: true))
            .contains("Keep every sentence in the language it was said in"))
    }
}

private final class Counter: @unchecked Sendable {
    private var count = 0
    var value: Int { count }
    func add() { count += 1 }
}
