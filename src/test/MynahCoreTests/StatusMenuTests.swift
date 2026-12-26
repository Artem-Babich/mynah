// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.4, R58): the menu-bar menu has no «Text polish» item and no «Retry polish model download»:
// polish is part of Mynah, not an option of the menu. Its download progress, error and «Retry» are in the
// Welcome window and Settings → General. When the polish model failed (download error, full disk), a greyed
// warning line under the status says polish is not working and where to fix it. The rest of the menu stays: status, recent dictations, «Speech model ›»,
// Settings…, How to use…, history, log, updates, «Allow pasting (Accessibility)…» while it is not allowed,
// «Reset error» after an error, Quit.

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
            case .speechModel: return "Speech model"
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
            "Ready", "Recent (click to copy)", "Hello", "Speech model", "Settings…", "How to use…",
            "Open history (JSON)", "Open log", "Check for Updates…", "Allow pasting (Accessibility)…", "Reset error", "Quit",
        ])
        #expect(!titles(StatusMenu.Input(status: "Ready")).contains("Allow pasting (Accessibility)…"))
    }
}
