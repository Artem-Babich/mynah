// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

extension SpeechModel {
    /// The model's language codes in its own order (as tinyasr names them); [] for Parakeet, which has
    /// no language option (R57).
    public var languages: [String] {
        switch self {
        case .parakeetV3: return []
        case .tinyasrEnRuUk: return ["en", "ru", "uk"]
        case .tinyasrBgSrHrBsSlMk: return ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"]
        }
    }
}

extension SpeechModel {
    /// The setup prompt is in Russian for a model that hears Russian (0.7.4); Parakeet v3's 25 languages include it.
    public var hearsRussian: Bool { self == .parakeetV3 || languages.contains("ru") }
}

/// Picker labels: each language in its own name, like the interface-language picker.
public enum RecognitionLanguage {
    private static let names: [String: String] = [
        "en": "English", "ru": "Русский", "uk": "Українська",
        "bg": "Български", "sr": "Српски (ћирилица)", "sr_latn": "Srpski (latinica)", "hr": "Hrvatski",
        "bs": "Bosanski", "sl": "Slovenščina", "mk": "Македонски",
    ]

    public static func name(_ code: String) -> String { names[code] ?? code }
}

extension AppSettings {
    /// The primary language of `model`, then its second one if chosen (R61); [] for Parakeet. Settings from 0.8.1 and
    /// older (checked languages, not yet migrated) are read with the migration rule, without the history.
    public func languages(for model: SpeechModel) -> [String] {
        guard !model.languages.isEmpty else { return [] }
        var stored: [String] = []
        for code in recognitionLanguages[model.rawValue] ?? [] where model.languages.contains(code) && !stored.contains(code) {
            stored.append(code)
        }
        if recognitionLanguageRoles, !stored.isEmpty { return Array(stored.prefix(2)) }
        return RecognitionLanguageMigration.roles(checked: stored, of: model, preferRussian: language == .ru)
    }

    public func primaryLanguage(for model: SpeechModel) -> String? { languages(for: model).first }
    public func secondaryLanguage(for model: SpeechModel) -> String? { languages(for: model).dropFirst().first }

    /// Choosing the second language as primary swaps the two. Unknown codes are ignored.
    public mutating func setPrimaryLanguage(_ code: String, for model: SpeechModel) {
        guard model.languages.contains(code) else { return }
        migrateRecognitionLanguages(historyMostlyCyrillic: false)
        let current = languages(for: model)
        var second = secondaryLanguage(for: model)
        if second == code { second = current.first }
        recognitionLanguages[model.rawValue] = [code] + (second.map { [$0] } ?? [])
    }

    /// nil = no second language. The primary language itself and unknown codes are ignored.
    public mutating func setSecondaryLanguage(_ code: String?, for model: SpeechModel) {
        guard let primary = primaryLanguage(for: model), code != primary else { return }
        if let code, !model.languages.contains(code) { return }
        migrateRecognitionLanguages(historyMostlyCyrillic: false)
        recognitionLanguages[model.rawValue] = [primary] + (code.map { [$0] } ?? [])
    }

    /// Once (0.8.2): the checked languages of every tinyasr model become its primary and second language. Returns
    /// whether anything was migrated (then the settings should be saved).
    @discardableResult
    public mutating func migrateRecognitionLanguages(historyMostlyCyrillic: Bool) -> Bool {
        guard !recognitionLanguageRoles else { return false }
        let preferRussian = language == .ru || historyMostlyCyrillic
        for model in SpeechModel.allCases where !model.languages.isEmpty {
            let checked = model.languages.filter((recognitionLanguages[model.rawValue] ?? []).contains)
            recognitionLanguages[model.rawValue] = RecognitionLanguageMigration.roles(
                checked: checked, of: model, preferRussian: preferRussian)
        }
        recognitionLanguageRoles = true
        return true
    }
}

/// From the checkboxes of 0.8.1 and older to a primary and a second language (R61).
public enum RecognitionLanguageMigration {
    /// Primary: Russian when it is checked and preferred (Russian interface, or a history mostly in Cyrillic), else
    /// the first checked language; second: the next checked one. Nothing checked = every language, as before.
    public static func roles(checked: [String], of model: SpeechModel, preferRussian: Bool) -> [String] {
        let enabled = checked.isEmpty ? model.languages : model.languages.filter(checked.contains)
        guard let first = enabled.first else { return [] }
        let primary = preferRussian && enabled.contains("ru") ? "ru" : first
        return [primary] + enabled.filter { $0 != primary }.prefix(1)
    }

    /// The dictations' Cyrillic letters outnumber their Latin ones.
    public static func mostlyCyrillic(_ texts: [String]) -> Bool {
        var cyrillic = 0
        var latin = 0
        for text in texts {
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                if (0x0400...0x04FF).contains(scalar.value) { cyrillic += 1 } else if scalar.isASCII { latin += 1 }
            }
        }
        return cyrillic > latin
    }
}

/// How a piece of speech is recognized with a primary and a second language (R61, 0.8.2). The library, given both,
/// takes the one it is surer of, and was often surer of English on Russian speech (short pieces, and long ones full of
/// English terms: 12–15 s measured). Recognized in one language only, speech in another mostly gives no words at all
/// (measured: ~80 % in both directions). So the primary language is used, and the second one only when the primary
/// heard (almost) nothing; the second wins only when it heard more.
public enum PrimaryLanguage {
    /// Fewer words than this per second of audio: the primary language heard (almost) nothing.
    static let minWordsPerSecond = 1.0 / 3

    /// `transcribe`: recognizes the piece in one language (its code).
    public static func recognize(seconds: Double, primary: String, secondary: String?,
                                 transcribe: (String) async throws -> String) async throws -> String {
        try await recognize(seconds: seconds, primary: primary, secondary: secondary, text: { $0 }, transcribe: transcribe)
    }

    /// The same for any result with a text (`Recognition`, 0.8.5: its unsure words come with it).
    public static func recognize<R>(seconds: Double, primary: String, secondary: String?, text: (R) -> String,
                                    transcribe: (String) async throws -> R) async throws -> R {
        let first = try await transcribe(primary)
        let heard = PolishGuard.words(text(first)).count
        guard let secondary, Double(heard) < seconds * minWordsPerSecond else { return first }
        let second = try await transcribe(secondary)
        return PolishGuard.words(text(second)).count > heard ? second : first
    }
}

/// The `langs` / `start_lang` arguments of tinyasr_file_new and tinyasr_session_new.
public enum TinyASRLanguages {
    /// nil, nil = no limit: all of the model's languages, starting from its first.
    public static func arguments(_ codes: [String]) -> (langs: String?, startLang: String?) {
        codes.isEmpty ? (nil, nil) : (codes.joined(separator: ","), codes[0])
    }

    /// The live bar recognizes in the primary language only (R61): `codes` = primary first.
    public static func liveArguments(_ codes: [String]) -> (langs: String?, startLang: String?) {
        arguments(Array(codes.prefix(1)))
    }
}
