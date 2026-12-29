// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.8.0, R54, R16): Mynah lives in the menu bar, so Sparkle's own window for an update found on a
// schedule would open behind my other windows and I would never see it. Instead, when a scheduled check (at launch
// and then every hour) finds a new version, nothing pops up: a small dot in the system accent colour appears on the
// menu-bar icon, and the menu's «Check for Updates…» item turns into «⬆︎ Update to 0.8.1…» («⬆︎ Обновить до
// 0.8.1…», 0.8.7: was a separate «⬆︎ Update available: 0.8.1…» under the status, see UpdateMenuItemTests). Clicking
// it opens Sparkle's standard window for that version (Install / Remind Me Later / Skip This Version). The dot and
// the item go away when the update is installed, when I skip this version, or when I chose
// Remind Me Later — then they come back at the next scheduled check that finds the update. «Check for Updates…»
// works as before: Sparkle shows its window right away, with no dot. Since nothing pops up by itself, a recording
// or a dictation is never interrupted by an update.

import Testing
@testable import MynahCore

@Suite("Update notice: dot on the icon and menu item (0.8.0)")
struct UpdateNoticeTests {
    @Test("Sparkle never opens its own window for a scheduled check: Mynah shows the update itself")
    func sparkleDoesNotShowScheduledUpdates() {
        #expect(UpdateNotice.sparkleShowsScheduledUpdates == false)
    }

    @Test("with no update found, there is no dot and no update item")
    func nothingByDefault() {
        let notice = UpdateNotice()
        #expect(notice.version == nil)
        #expect(!notice.showsDot)
    }

    @Test("a scheduled check that finds 0.8.1 puts the dot on the icon and remembers the version for the menu")
    func scheduledCheckFindsUpdate() {
        var notice = UpdateNotice()
        notice.updateFound(version: "0.8.1", shownBySparkle: false)
        #expect(notice.version == "0.8.1")
        #expect(notice.showsDot)
    }

    @Test("an update found by «Check for Updates…» is shown in Sparkle's window right away, with no dot")
    func manualCheckShowsSparkleWindow() {
        var notice = UpdateNotice()
        notice.updateFound(version: "0.8.1", shownBySparkle: true)
        #expect(notice.version == nil)
        #expect(!notice.showsDot)
    }

    @Test("the dot and the item go away when the update session ends: installed, skipped, or Remind Me Later")
    func sessionEndClearsNotice() {
        var notice = UpdateNotice()
        notice.updateFound(version: "0.8.1", shownBySparkle: false)
        notice.sessionFinished()
        #expect(notice.version == nil)
        #expect(!notice.showsDot)
    }

    @Test("after Remind Me Later, the next scheduled check that finds the update brings the dot and the item back")
    func remindMeLaterComesBack() {
        var notice = UpdateNotice()
        notice.updateFound(version: "0.8.1", shownBySparkle: false)
        notice.sessionFinished()
        notice.updateFound(version: "0.8.1", shownBySparkle: false)
        #expect(notice.version == "0.8.1")
        #expect(notice.showsDot)
    }

    // 0.8.7: «menuItemUnderStatus» and «menuItemTitle» (the item under the status, «⬆︎ Update available: 0.8.1…»)
    // are replaced by UpdateMenuItemTests: the item now takes the place of «Check for Updates…».

    @Test("other items keep their titles when a version is passed")
    func otherTitlesUnchanged() {
        for action in StatusMenu.Action.allCases where ![.update, .updateInstallsSoon].contains(action) {
            #expect(action.title(.en, version: "0.8.1") == action.title(.en))
        }
    }

    @Test("without an update, the menu has no update item", arguments: AppLanguage.allCases)
    func noUpdateNoItem(_ lang: AppLanguage) {
        let items = StatusMenu.items(StatusMenu.Input(status: "Ready", recent: ["Hello"]), lang)
        #expect(!items.contains(.action(.update)))
    }

    @Test("the update item has no shortcut and opens no Settings page")
    func updateItemPlain() {
        #expect(StatusMenu.Action.update.keyEquivalent == "")
        #expect(StatusMenu.Action.update.opensPage == nil)
    }
}
