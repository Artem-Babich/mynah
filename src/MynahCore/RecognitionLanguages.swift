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

/// Checkbox labels: each language in its own name, like the interface-language picker.
public enum RecognitionLanguage {
    private static let names: [String: String] = [
        "en": "English", "ru": "Русский", "uk": "Українська",
        "bg": "Български", "sr": "Српски (ћирилица)", "sr_latn": "Srpski (latinica)", "hr": "Hrvatski",
        "bs": "Bosanski", "sl": "Slovenščina", "mk": "Македонски",
    ]

    public static func name(_ code: String) -> String { names[code] ?? code }
}

extension AppSettings {
    /// The checked recognition languages of `model`, in the model's order. Nothing stored (or nothing
    /// the model still knows) = all of them, the behaviour from before the option existed.
    public func languages(for model: SpeechModel) -> [String] {
        let stored = Set(recognitionLanguages[model.rawValue] ?? [])
        let checked = model.languages.filter(stored.contains)
        return checked.isEmpty ? model.languages : checked
    }

    /// Checks or unchecks one language of `model`; the last checked one stays, unknown codes are ignored.
    public mutating func setLanguage(_ code: String, enabled: Bool, for model: SpeechModel) {
        guard model.languages.contains(code) else { return }
        var checked = Set(languages(for: model))
        if enabled {
            checked.insert(code)
        } else {
            checked.remove(code)
        }
        guard !checked.isEmpty else { return }
        recognitionLanguages[model.rawValue] = model.languages.filter(checked.contains)
    }
}

/// The `langs` / `start_lang` arguments of tinyasr_file_new and tinyasr_session_new.
public enum TinyASRLanguages {
    /// nil, nil = no limit: all of the model's languages, starting from its first.
    public static func arguments(_ codes: [String]) -> (langs: String?, startLang: String?) {
        codes.isEmpty ? (nil, nil) : (codes.joined(separator: ","), codes[0])
    }
}
