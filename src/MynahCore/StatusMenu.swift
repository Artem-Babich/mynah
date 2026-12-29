// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What the menu-bar menu lists, top to bottom. Pure: the app turns each item into an NSMenuItem. No text polish item
/// (0.7.4, R58): its progress, error and «Retry» are in the Welcome window and Settings → General. No «Speech model ›»
/// submenu (0.7.8, R47): the model is chosen in Settings → General, which also shows its download and error.
/// An update Mynah knows about turns «Check for Updates…» into «⬆︎ Update to X…», highlighted (0.8.7, R54; 0.8.0 had
/// a separate item under the status).
public enum StatusMenu {
    public enum Item: Equatable, Sendable {
        /// Greyed-out text: the status line, a hotkey warning, «No recordings yet», «Recent».
        case info(String)
        case separator
        /// A recent dictation: the shortened title; clicking copies the full text.
        case recent(title: String, text: String)
        case action(Action)
    }

    public enum Action: Equatable, Sendable, CaseIterable {
        /// No «Open history (JSON)» and no «Open log» (0.7.7): they are buttons in Settings → General (GeneralFileButton).
        case settings, howToUse, checkForUpdates, grantAccessibility, resetError, quit
        /// «⚠️ Polish isn't working» under the status while the polish model failed (0.7.5): opens Settings → General.
        case polishFailed
        /// «⬆︎ Update to 0.8.7…» in place of «Check for Updates…» while a scheduled check found an update or its
        /// automatic install failed (0.8.7, R54; 0.8.0: «⬆︎ Update available: …» under the status): opens Sparkle's
        /// standard window for it, like «Check for Updates…».
        case update
        /// «⬆︎ 0.8.7 will install automatically…» in the same place while a downloaded update waits for Mynah to be idle to install
        /// itself («Install updates automatically», 0.8.7): opens Sparkle's window, which offers to install it now.
        case updateInstallsSoon

        /// Drawn bold in the system accent colour: the two update items.
        public var isHighlighted: Bool { self == .update || self == .updateInstallsSoon }

        /// `version`: the update's version, used only by the two update items.
        public func title(_ language: AppLanguage = L.current, version: String? = nil) -> String {
            switch self {
            case .update: return "⬆︎ " + L.f(.menuUpdateTo, language, version ?? "")
            case .updateInstallsSoon: return "⬆︎ " + L.f(.menuUpdateInstallsSoon, language, version ?? "")
            case .settings: return L.t(.menuSettings, language)
            case .howToUse: return L.t(.menuHowToUse, language)
            case .checkForUpdates: return L.t(.menuCheckForUpdates, language)
            case .grantAccessibility: return L.t(.menuGrantAccessibility, language)
            case .resetError: return L.t(.menuResetError, language)
            case .quit: return L.t(.menuQuit, language)
            case .polishFailed: return "⚠️ " + L.t(.menuPolishFailed, language)
            }
        }

        /// The Settings page the item opens (nil: not a Settings item).
        public var opensPage: SettingsPage? { self == .polishFailed ? .general : nil }

        public var keyEquivalent: String {
            switch self {
            case .settings: return ","
            case .quit: return "q"
            default: return ""
            }
        }
    }

    public struct Input: Equatable, Sendable {
        public var status: String
        public var hotkeyWarning: String?
        public var recent: [String]
        public var accessibilityTrusted: Bool
        public var hasError: Bool
        /// The polish model failed (download error, full disk): a warning line under the status (0.7.4).
        public var polishFailed: Bool
        /// The version a scheduled check found (UpdateNotice.version): «⬆︎ Update to …» (0.8.7).
        public var update: String?
        /// The downloaded version waiting to install itself (UpdateNotice.installing): «⬆︎ … will install automatically…» (0.8.7).
        public var installingUpdate: String?

        public init(status: String, hotkeyWarning: String? = nil, recent: [String] = [], accessibilityTrusted: Bool = true,
                    hasError: Bool = false, polishFailed: Bool = false, update: String? = nil,
                    installingUpdate: String? = nil) {
            self.status = status
            self.hotkeyWarning = hotkeyWarning
            self.recent = recent
            self.accessibilityTrusted = accessibilityTrusted
            self.hasError = hasError
            self.polishFailed = polishFailed
            self.update = update
            self.installingUpdate = installingUpdate
        }
    }

    public static func items(_ input: Input, _ language: AppLanguage = L.current) -> [Item] {
        var items: [Item] = [.info(input.status)]
        if input.polishFailed { items.append(.action(.polishFailed)) }
        if let warning = input.hotkeyWarning { items.append(.info("⚠️ " + L.f(.hotkeyTaken, language, warning))) }
        items.append(.separator)
        if input.recent.isEmpty {
            items.append(.info(L.t(.historyEmpty, language)))
        } else {
            items.append(.info(L.t(.recentHeader, language)))
            for text in input.recent.prefix(10) {
                items.append(.recent(title: text.count > 60 ? String(text.prefix(60)) + "…" : text, text: text))
            }
        }
        items.append(.separator)
        // An update Mynah knows about takes the place of «Check for Updates…» (0.8.7).
        var updates = Action.checkForUpdates
        if input.installingUpdate != nil { updates = .updateInstallsSoon }
        if input.update != nil { updates = .update }
        items += [.action(.settings), .action(.howToUse), .action(updates)]
        if !input.accessibilityTrusted { items.append(.action(.grantAccessibility)) }
        if input.hasError { items.append(.action(.resetError)) }
        items += [.separator, .action(.quit)]
        return items
    }
}
