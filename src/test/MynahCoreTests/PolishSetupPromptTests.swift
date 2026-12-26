// SPDX-License-Identifier: GPL-3.0-or-later
// User story (2026-12-26): I don't know how to write a good polish instruction (R58) for a small local model. Under
// the «Polish instruction» field there is «Copy setup prompt». It copies a ready prompt to the clipboard and says for
// a couple of seconds «Copied. Paste it into ChatGPT or Claude, answer the questions, paste the result here». The
// chatbot then asks me one question at a time (languages, where the text goes, tone, sentence length, punctuation,
// emoji, slang, lists, what never to change — with suggested answers, about 8 questions at most) and gives me a
// finished instruction in one code block that fits the field. The prompt is in my interface language (0.7.4: or
// Russian when the speech model hears Russian, see PolishMandatoryTests) and is built when I press the button: it
// states the field's real limit, that the frame (format, language and alphabet, Dictionary terms, never answering
// the dictation) is built in, that the built-in instruction only fixes punctuation and misheard words while my own
// may change the style, and my current instruction when I changed it. It never contains my Dictionary or anything
// else personal.
import Foundation
import Testing
@testable import MynahCore

@Suite("Polish setup prompt")
struct PolishSetupPromptTests {
    /// A speech model that does not hear Russian, so the interface language alone picks the prompt's language.
    private func settings(_ language: AppLanguage, instruction: String? = nil) -> AppSettings {
        var s = AppSettings()
        s.language = language
        s.speechModel = .tinyasrBgSrHrBsSlMk
        if let instruction { s.setPolishInstruction(instruction) }
        return s
    }

    @Test("the prompt states the field's real character limit", arguments: AppLanguage.allCases)
    func limit(language: AppLanguage) {
        let text = PolishSetupPrompt.text(for: settings(language))
        #expect(text.contains(String(PolishPrompt.maxInstructionLength)))
    }

    @Test("the prompt is in the interface language")
    func language() {
        let en = PolishSetupPrompt.text(for: settings(.en))
        let ru = PolishSetupPrompt.text(for: settings(.ru))
        #expect(en.contains("one question at a time"))
        #expect(!en.contains("по одному вопросу"))
        #expect(ru.contains("по одному вопросу"))
        #expect(!ru.contains("one question at a time"))
    }

    @Test("my current instruction is included when I changed it; the default one is only mentioned",
          arguments: AppLanguage.allCases)
    func currentInstruction(language: AppLanguage) {
        let custom = PolishSetupPrompt.text(for: settings(language, instruction: "Пиши коротко, без канцелярита."))
        let plain = PolishSetupPrompt.text(for: settings(language))
        #expect(custom.contains("Пиши коротко, без канцелярита."))
        #expect(!plain.contains(PolishPrompt.defaultInstruction))
    }

    @Test("the prompt says the frame is built in and asks for imperative rules without long examples")
    func builtIn() {
        let en = PolishSetupPrompt.text(for: settings(.en))
        #expect(en.contains("Qwen3-4B"))
        #expect(en.contains("imperative"))
        #expect(en.contains("built in"))
        #expect(en.contains("code block"))
        let ru = PolishSetupPrompt.text(for: settings(.ru))
        #expect(ru.contains("Qwen3-4B"))
        #expect(ru.contains("повелительном наклонении"))
        #expect(ru.contains("встроено"))
        #expect(ru.contains("блоком кода"))
    }

    @Test("the prompt never contains my Dictionary", arguments: AppLanguage.allCases)
    func noDictionary(language: AppLanguage) {
        var s = settings(language)
        s.replacements = [Replacement(from: "кубер", to: "Kubernetes-secret-term")]
        let text = PolishSetupPrompt.text(for: s)
        #expect(!text.contains("Kubernetes-secret-term"))
        #expect(!text.contains("кубер"))
    }

    @Test("the prompt fits a chat message comfortably", arguments: AppLanguage.allCases)
    func size(language: AppLanguage) {
        let text = PolishSetupPrompt.text(for: settings(language,
                                                        instruction: String(repeating: "x", count: PolishPrompt.maxInstructionLength)))
        #expect(text.count <= 4000)
    }

    @Test("«Copy setup prompt» puts the prompt for the current settings on the clipboard")
    func copy() {
        var copied: [String] = []
        let s = settings(.ru, instruction: "Пиши формально.")
        PolishSetupPrompt.copy(for: s) { copied.append($0) }
        #expect(copied == [PolishSetupPrompt.text(for: s)])
    }

    @Test("the button and the confirmation exist in both languages")
    func labels() {
        #expect(L.t(.polishSetupCopy, .en) == "Copy setup prompt")
        #expect(L.t(.polishSetupCopy, .ru) == "Скопировать промпт для настройки")
        #expect(L.t(.polishSetupCopied, .ru).contains("ChatGPT"))
    }
}
