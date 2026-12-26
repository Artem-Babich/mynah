// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What the menu-bar menu lists, top to bottom. Pure: the app turns each item into an NSMenuItem.
public enum StatusMenu {
    public enum Item: Equatable, Sendable {
        /// Greyed-out text: the status line, a hotkey warning, «No recordings yet», «Recent».
        case info(String)
        case separator
        /// A recent dictation: the shortened title; clicking copies the full text.
        case recent(title: String, text: String)
        /// «Speech model ›» submenu (R47).
        case speechModel
        /// «Text polish» switch (R58): title with the state's detail, checked when on, greyed out when unsupported.
        case textPolish(title: String, checked: Bool, enabled: Bool)
        case action(Action)
    }

    public enum Action: Equatable, Sendable, CaseIterable {
        case retryPolish, settings, howToUse, openHistory, openLog, checkForUpdates, grantAccessibility, resetError, quit

        public func title(_ language: AppLanguage = L.current) -> String {
            switch self {
            case .retryPolish: return L.t(.menuRetryPolish, language)
            case .settings: return L.t(.menuSettings, language)
            case .howToUse: return L.t(.menuHowToUse, language)
            case .openHistory: return L.t(.menuOpenHistory, language)
            case .openLog: return L.t(.menuOpenLog, language)
            case .checkForUpdates: return L.t(.menuCheckForUpdates, language)
            case .grantAccessibility: return L.t(.menuGrantAccessibility, language)
            case .resetError: return L.t(.menuResetError, language)
            case .quit: return L.t(.menuQuit, language)
            }
        }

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
        public var polish: PolishState
        public var polishOn: Bool
        public var accessibilityTrusted: Bool
        public var hasError: Bool

        public init(status: String, hotkeyWarning: String? = nil, recent: [String] = [], polish: PolishState = .off,
                    polishOn: Bool = false, accessibilityTrusted: Bool = true, hasError: Bool = false) {
            self.status = status
            self.hotkeyWarning = hotkeyWarning
            self.recent = recent
            self.polish = polish
            self.polishOn = polishOn
            self.accessibilityTrusted = accessibilityTrusted
            self.hasError = hasError
        }
    }

    public static func items(_ input: Input, _ language: AppLanguage = L.current) -> [Item] {
        var items: [Item] = [.info(input.status)]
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
        items.append(.speechModel)
        let title = [L.t(.textPolish, language), input.polish.detail(language)].compactMap { $0 }.joined(separator: " — ")
        items.append(.textPolish(title: title, checked: input.polishOn && input.polish != .unsupported,
                                 enabled: input.polish != .unsupported))
        if input.polish.canRetry { items.append(.action(.retryPolish)) }
        items += [.action(.settings), .action(.howToUse), .action(.openHistory), .action(.openLog),
                  .action(.checkForUpdates)]
        if !input.accessibilityTrusted { items.append(.action(.grantAccessibility)) }
        if input.hasError { items.append(.action(.resetError)) }
        items += [.separator, .action(.quit)]
        return items
    }
}
