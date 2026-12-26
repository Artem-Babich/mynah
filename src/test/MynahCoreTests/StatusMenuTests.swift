// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.4, R58): the menu-bar menu has no «Text polish» item and no «Retry polish model download»:
// polish is part of Mynah, not an option of the menu. Its download progress, error and «Retry» are in the
// Welcome window and Settings → General. The rest of the menu stays: status, recent dictations, «Speech model ›»,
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

    @Test("the menu has no text polish item and no «Retry polish model download» (the menu does not even get the polish state)")
    func noPolishItem() {
        let all = titles(StatusMenu.Input(status: "Ready", recent: ["Hello"], accessibilityTrusted: false, hasError: true))
        #expect(!all.contains { $0.localizedCaseInsensitiveContains("polish") })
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
