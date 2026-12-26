// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// «Copy setup prompt» (R58, 2026-12-26): a prompt for any chatbot (ChatGPT, Claude) that interviews the user and
/// writes a polish instruction that fits the field. Built at the press of the button from the interface language,
/// the field's limit, the «Allow style changes» switch and the user's own instruction — never from the Dictionary
/// or anything else personal.
public enum PolishSetupPrompt {
    public static func text(for settings: AppSettings) -> String {
        let language = settings.language
        let limit = PolishPrompt.maxInstructionLength
        let custom = settings.polishInstruction.map(PolishPrompt.sanitizeInstruction).flatMap { $0.isEmpty ? nil : $0 }
        let current = custom.map { "\n```\n\($0)\n```" } ?? (language == .en ? " the built-in default (light corrections only)." : " встроенная по умолчанию (только лёгкие исправления).")
        let switchName = L.t(.polishAllowStyle, language)
        let switchState: String
        switch (language, settings.polishAllowStyleChanges) {
        case (.en, true): switchState = "«\(switchName)» is on: the model may rephrase."
        case (.en, false): switchState = "«\(switchName)» is off. Warn me: while it is off, the result must match my words one to one, so style rules barely work — only punctuation and fixing misheard words. If the style I want needs rephrasing, tell me to turn it on."
        case (.ru, true): switchState = "«\(switchName)» включено: модель может перефразировать."
        case (.ru, false): switchState = "«\(switchName)» выключено. Предупреди меня: пока оно выключено, результат должен совпадать с моими словами один к одному, поэтому правила стиля почти не сработают — только пунктуация и исправление неверно распознанных слов. Если нужный мне стиль требует перефразирования, скажи включить его."
        }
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
