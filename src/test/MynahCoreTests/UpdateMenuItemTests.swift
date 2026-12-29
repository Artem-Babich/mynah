// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.8.7, R54, R16): when I look for updates I look at the bottom of the menu, where «Check for
// Updates…» lives. Once Mynah already knows a new version is out (a scheduled check found it, or its automatic
// install failed), that very item says so: «⬆︎ Update to 0.8.7…» («⬆︎ Обновить до 0.8.7…»), in bold and in the
// system accent colour, and clicking it opens Sparkle's window for that version. There is no second update item
// under the status any more; the dot on the icon stays. With «Install updates automatically» on, a downloaded update
// that waits for Mynah to be idle shows there too, honestly: «⬆︎ 0.8.7 will install automatically…» («⬆︎ 0.8.7
// установится автоматически…»), still with no dot; clicking it opens Sparkle's window, which offers to install it right away. With no
// update known the item is the plain «Check for Updates…», as before.

import Testing
@testable import MynahCore

@Suite("Update menu item in place of «Check for Updates…» (0.8.7)")
struct UpdateMenuItemTests {
    private func bottom(_ input: StatusMenu.Input, _ lang: AppLanguage) -> [StatusMenu.Item] {
        let items = StatusMenu.items(input, lang)
        let settings = items.firstIndex(of: .action(.settings))!
        return Array(items[settings...].prefix(3))
    }

    @Test("with an update found, «⬆︎ Update to 0.8.7…» takes the place of «Check for Updates…», after How to use",
          arguments: AppLanguage.allCases)
    func updateReplacesCheck(_ lang: AppLanguage) {
        let input = StatusMenu.Input(status: "Ready", recent: ["Hello"], update: "0.8.7")
        #expect(bottom(input, lang) == [.action(.settings), .action(.howToUse), .action(.update)])
        #expect(!StatusMenu.items(input, lang).contains(.action(.checkForUpdates)), "no «Check for Updates…» next to it")
    }

    @Test("with an update found, there is no update item under the status: only the polish warning sits there",
          arguments: AppLanguage.allCases)
    func noDuplicateUnderStatus(_ lang: AppLanguage) {
        let items = StatusMenu.items(StatusMenu.Input(status: "Ready", polishFailed: true, update: "0.8.7"), lang)
        #expect(Array(items.prefix(3)) == [.info("Ready"), .action(.polishFailed), .separator])
        #expect(items.filter { $0 == .action(.update) }.count == 1, "the update item appears once")
    }

    @Test("with no update known, the item is the plain «Check for Updates…»", arguments: AppLanguage.allCases)
    func plainCheckWithoutUpdate(_ lang: AppLanguage) {
        let input = StatusMenu.Input(status: "Ready", recent: ["Hello"])
        #expect(bottom(input, lang) == [.action(.settings), .action(.howToUse), .action(.checkForUpdates)])
        #expect(!StatusMenu.items(input, lang).contains(.action(.updateInstallsSoon)))
    }

    @Test("the item reads «⬆︎ Update to 0.8.7…» in English and «⬆︎ Обновить до 0.8.7…» in Russian")
    func updateTitle() {
        #expect(StatusMenu.Action.update.title(.en, version: "0.8.7") == "⬆︎ Update to 0.8.7…")
        #expect(StatusMenu.Action.update.title(.ru, version: "0.8.7") == "⬆︎ Обновить до 0.8.7…")
    }

    @Test("a downloaded update waiting to install itself shows «⬆︎ 0.8.7 will install automatically…» in place of «Check for Updates…»",
          arguments: AppLanguage.allCases)
    func installsSoonReplacesCheck(_ lang: AppLanguage) {
        let input = StatusMenu.Input(status: "Ready", recent: ["Hello"], installingUpdate: "0.8.7")
        #expect(bottom(input, lang) == [.action(.settings), .action(.howToUse), .action(.updateInstallsSoon)])
        #expect(StatusMenu.items(input, lang)[1] == .separator, "nothing extra under the status")
    }

    @Test("the waiting update reads «⬆︎ 0.8.7 will install automatically…» in English and «⬆︎ 0.8.7 установится автоматически…» in Russian")
    func installsSoonTitle() {
        #expect(StatusMenu.Action.updateInstallsSoon.title(.en, version: "0.8.7") == "⬆︎ 0.8.7 will install automatically…")
        #expect(StatusMenu.Action.updateInstallsSoon.title(.ru, version: "0.8.7") == "⬆︎ 0.8.7 установится автоматически…")
    }

    @Test("only the two update items are highlighted (bold, accent colour); «Check for Updates…» and the rest are plain")
    func highlighted() {
        for action in StatusMenu.Action.allCases {
            #expect(action.isHighlighted == [.update, .updateInstallsSoon].contains(action), "\(action)")
        }
    }

    @Test("the waiting update has no shortcut and opens no Settings page")
    func installsSoonPlain() {
        #expect(StatusMenu.Action.updateInstallsSoon.keyEquivalent == "")
        #expect(StatusMenu.Action.updateInstallsSoon.opensPage == nil)
    }

    @Test("a downloaded update waiting to install itself is remembered for the menu, with no dot")
    func noticeRemembersWaitingUpdate() {
        var notice = UpdateNotice()
        notice.updateFound(version: "0.8.7", shownBySparkle: false)
        notice.autoInstallPending(version: "0.8.7")
        #expect(notice.installing == "0.8.7")
        #expect(notice.version == nil)
        #expect(!notice.showsDot)
    }

    @Test("when the automatic install fails, the menu goes back from «will install automatically» to «⬆︎ Update to 0.8.7…»")
    func failedInstallBackToUpdate() {
        var notice = UpdateNotice()
        notice.autoInstallPending(version: "0.8.7")
        notice.autoInstallFailed(version: "0.8.7")
        #expect(notice.installing == nil)
        #expect(notice.version == "0.8.7")
    }

    @Test("closing Sparkle's window for the waiting update keeps «will install automatically»: Mynah still installs it when idle")
    func sessionEndKeepsWaitingUpdate() {
        var notice = UpdateNotice()
        notice.autoInstallPending(version: "0.8.7")
        notice.sessionFinished()
        #expect(notice.installing == "0.8.7")
    }
}
