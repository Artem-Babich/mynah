// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// «Copy setup prompt» (R58, 2026-12-26): a prompt for any chatbot (ChatGPT, Claude) that interviews the user and
/// writes a polish instruction that fits the field. Built at the press of the button from the field's limit and the
/// user's own instruction — never from the Dictionary or anything else personal. In Russian when the interface is
/// Russian or the speech model hears Russian (0.7.4), otherwise in English.
public enum PolishSetupPrompt {
    public static func text(for settings: AppSettings) -> String {
        let language: AppLanguage = settings.language == .ru || settings.speechModel.hearsRussian ? .ru : .en
        let limit = PolishPrompt.maxInstructionLength
        let custom = settings.polishInstruction.map(PolishPrompt.sanitizeInstruction).flatMap { $0.isEmpty ? nil : $0 }
        let current = custom.map { "\n```\n\($0)\n```" } ?? (language == .en ? " the built-in default (light corrections only)." : " встроенная по умолчанию (только лёгкие исправления).")
        let switchState = language == .en
            ? "With the built-in instruction the result must match my words one to one: only punctuation and misheard words are fixed. With my own instruction the model may rephrase and change the style."
            : "Со встроенной инструкцией результат должен совпадать с моими словами один к одному: исправляются только пунктуация и неверно распознанные слова. Со своей инструкцией модель может перефразировать и менять стиль."
        return language == .en ? english(limit: limit, switchState: switchState, current: current)
            : russian(limit: limit, switchState: switchState, current: current)
    }

    /// The button: puts the prompt for the current settings on the clipboard (`write`: the pasteboard).
    public static func copy(for settings: AppSettings, write: (String) -> Void) {
        write(text(for: settings))
    }

    private static func english(limit: Int, switchState: String, current: String) -> String {
        """
        Help me write a style instruction for Mynah, a dictation app for macOS.

        How it works: a small local model (Qwen3-4B) edits every dictated text right before it is pasted. Besides fixed built-in rules it follows a short instruction from me — that is what you will write.

        Rules for the instruction:
        - at most \(limit) characters;
        - short, concrete style rules in the imperative mood ("Write…", "Remove…", "Keep…"), all in one language;
        - no long examples: the model is small and speed matters;
        - nothing about the input or output format, keeping the language and alphabet, or my Dictionary terms — all of that is built in, and the model never answers or carries out what I dictate.

        My current settings:
        - \(switchState)
        - Current instruction:\(current)

        How to proceed: ask me one question at a time, each with suggested answers to pick from, about 8 questions at most: which languages I dictate in; where the text goes (chats, email, code, documents); tone and formality; sentence length; punctuation and dashes; emoji; whether to keep slang and swearing; paragraphs and lists; what must never change. Then give the final instruction as one code block of at most \(limit) characters, and one line on how to check it.
        """
    }

    private static func russian(limit: Int, switchState: String, current: String) -> String {
        """
        Помоги мне написать инструкцию стиля для Mynah — приложения для диктовки на macOS.

        Как это работает: маленькая локальная модель (Qwen3-4B) правит каждый продиктованный текст прямо перед вставкой. Кроме встроенных правил она следует моей короткой инструкции — её ты и напишешь.

        Правила для инструкции:
        - не длиннее \(limit) символов;
        - короткие конкретные правила стиля в повелительном наклонении («Пиши…», «Убирай…», «Сохраняй…»), на одном языке;
        - без длинных примеров: модель маленькая, важна скорость;
        - ничего про формат ввода и вывода, сохранение языка и алфавита и термины моего Словаря — это всё встроено, а отвечать на продиктованное или выполнять его модель не будет.

        Мои текущие настройки:
        - \(switchState)
        - Текущая инструкция:\(current)

        Как действовать: задавай мне по одному вопросу, к каждому предлагай варианты ответа, всего не больше ~8 вопросов: на каких языках я диктую; куда идёт текст (чаты, почта, код, документы); тон и формальность; длина фраз; пунктуация и тире; эмодзи; оставлять ли сленг и мат; абзацы и списки; что никогда не менять. Потом выдай итоговую инструкцию одним блоком кода не длиннее \(limit) символов и одну строку о том, как её проверить.
        """
    }
}
