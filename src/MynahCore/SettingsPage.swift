// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The Settings window's pages, in sidebar order.
public enum SettingsPage: String, CaseIterable, Identifiable {
    case home, general, shortcuts, sound, vocabulary  // 0.7.9 (was: home, shortcuts, vocabulary, sound, general)
    public var id: String { rawValue }

    public func title(_ lang: AppLanguage) -> String {
        switch self {
        case .home: return L.t(.pageHome, lang)
        case .vocabulary: return L.t(.pageVocabulary, lang)
        case .shortcuts: return L.t(.pageShortcuts, lang)
        case .sound: return L.t(.pageSound, lang)
        case .general: return L.t(.pageGeneral, lang)
        }
    }

    public var icon: String {
        switch self {
        case .home: return "house"
        case .vocabulary: return "character.book.closed"
        case .shortcuts: return "keyboard"
        case .sound: return "speaker.wave.2"
        case .general: return "gearshape"
        }
    }
}

/// The row of buttons in Settings → General that open Mynah's files, left to right (0.7.7: the log and the history
/// left the menu-bar menu).
public enum GeneralFileButton: CaseIterable, Identifiable {
    case openLog, openHistory, openDataFolder
    public var id: Self { self }

    public func title(_ lang: AppLanguage) -> String {
        switch self {
        case .openLog: return L.t(.openLog, lang)
        case .openHistory: return L.t(.openHistory, lang)
        case .openDataFolder: return L.t(.openDataFolder, lang)
        }
    }
}
