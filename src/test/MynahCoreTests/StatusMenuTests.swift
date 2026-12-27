// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.4, R58): the menu-bar menu has no «Text polish» item and no «Retry polish model download»:
// polish is part of Mynah, not an option of the menu. Its download progress, error and «Retry» are in the
// Welcome window and Settings → General. When the polish model failed (download error, full disk), a greyed
// warning line under the status says polish is not working and where to fix it. The rest of the menu stays: status, recent dictations,
// Settings…, How to use…, updates, «Allow pasting (Accessibility)…» while it is not allowed,
// «Reset error» after an error, Quit.
// 0.7.7: the menu has no «Open history (JSON)» and no «Open log»: they are buttons in Settings → General.

import Testing
@testable import MynahCore

@Suite("Menu-bar menu (0.7.4)")
struct StatusMenuTests {
    private func titles(_ input: StatusMenu.Input) -> [String] {
        StatusMenu.items(input, .en).compactMap { item in
            switch item {
            case .info(let text): return text
            case .separator: return nil
            case .recent(let title, _): return title
            case .action(let action): return action.title(.en)
            }
        }
    }

    @Test("the menu has no text polish item and no «Retry polish model download»")
    func noPolishItem() {
        let all = titles(StatusMenu.Input(status: "Ready", recent: ["Hello"], accessibilityTrusted: false, hasError: true))
        #expect(!all.contains { $0.localizedCaseInsensitiveContains("polish") })
    }

    @Test("when the polish model failed, a short «⚠️ Polish isn't working» item under the status opens Settings → General")
    func polishProblem() {
        let items = StatusMenu.items(StatusMenu.Input(status: "Ready", polishFailed: true), .en)
        #expect(items.prefix(2) == [.info("Ready"), .action(.polishFailed)])
        #expect(StatusMenu.Action.polishFailed.title(.en) == "⚠️ Polish isn't working")
        #expect(StatusMenu.Action.polishFailed.title(.ru) == "⚠️ Полировка не работает")
        #expect(StatusMenu.Action.polishFailed.opensPage == .general)
        #expect(!titles(StatusMenu.Input(status: "Ready")).contains { $0.hasPrefix("⚠️") })
    }

    @Test("the rest of the menu stays, in order; «Allow pasting» only while Accessibility is not allowed")
    func restOfMenu() {
        #expect(titles(StatusMenu.Input(status: "Ready", recent: ["Hello"], accessibilityTrusted: false, hasError: true)) == [
            "Ready", "Recent (click to copy)", "Hello", "Settings…", "How to use…",
            "Check for Updates…", "Allow pasting (Accessibility)…", "Reset error", "Quit",
        ])
        #expect(!titles(StatusMenu.Input(status: "Ready")).contains("Allow pasting (Accessibility)…"))
    }

    @Test("the menu has no «Open history (JSON)» and no «Open log» in either language: they are in Settings → General (0.7.7)",
          arguments: AppLanguage.allCases)
    func noHistoryOrLogItems(_ lang: AppLanguage) {
        let input = StatusMenu.Input(status: "Ready", recent: ["Hello"], accessibilityTrusted: false, hasError: true,
                                     polishFailed: true)
        let all = StatusMenu.items(input, lang).compactMap { item -> String? in
            if case .action(let action) = item { return action.title(lang) }
            return nil
        }
        for banned in ["Open history (JSON)", "Open log", "Открыть историю (JSON)", "Открыть лог"] {
            #expect(!all.contains(banned))
        }
        #expect(!all.contains { $0.localizedCaseInsensitiveContains("JSON") })
    }
}

// User story (0.7.8, R16, R47): the menu-bar menu has no «Speech model ›» submenu. I choose the speech model only in
// Settings → General (and in the Welcome checklist). The menu keeps, in order: the status (and the polish warning),
// recent dictations, Settings…, How to use…, Check for Updates…, Quit.
@Suite("Menu-bar menu: no speech model submenu (0.7.8)")
struct StatusMenuNoModelTests {
    @Test("the menu lists status, recent dictations, Settings…, How to use…, Check for Updates…, Quit — no «Speech model»",
          arguments: AppLanguage.allCases)
    func noSpeechModel(_ lang: AppLanguage) {
        #expect(StatusMenu.items(StatusMenu.Input(status: "Ready", recent: ["Hello"]), lang) == [
            .info("Ready"), .separator, .info(L.t(.recentHeader, lang)), .recent(title: "Hello", text: "Hello"), .separator,
            .action(.settings), .action(.howToUse), .action(.checkForUpdates), .separator, .action(.quit),
        ])
    }

    @Test("with the polish warning and no recordings, the menu still has no «Speech model»", arguments: AppLanguage.allCases)
    func noSpeechModelWhenPolishFailed(_ lang: AppLanguage) {
        #expect(StatusMenu.items(StatusMenu.Input(status: "Ready", polishFailed: true), lang) == [
            .info("Ready"), .action(.polishFailed), .separator, .info(L.t(.historyEmpty, lang)), .separator,
            .action(.settings), .action(.howToUse), .action(.checkForUpdates), .separator, .action(.quit),
        ])
    }
}
