// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.8.4, R54): in Settings → General → Application there is a switch «Install updates automatically»
// («Устанавливать обновления автоматически»), off by default. With it off nothing changes: an update found by a
// scheduled check shows the dot on the icon and «⬆︎ Update to …» in the menu, and installs when I click it.
// With it on, Mynah downloads a new version in the background and installs it by itself, with no Sparkle window:
// Mynah lives in the menu bar and is almost never quit, so it does not wait for a quit — it relaunches into the new
// version as soon as it is idle. Idle means: no recording, recognition, polish or paste is going on, no model is
// downloading and no Mynah window (Settings, Welcome) is open; and it stayed so for a few seconds, so a dictation I
// start right after the previous one is never cut. If I am dictating, it waits for the dictation to end. While the
// update installs itself there is no dot, and the menu says «⬆︎ … will install automatically…» (0.8.7, was: no update item;
// see UpdateMenuItemTests); if the install fails, the dot and «⬆︎ Update to …» come back
// (so I can install by hand) and the error goes to the log. My settings and history are files, so nothing is lost
// across the relaunch. Turning the switch off while an update waits brings the dot and the item back.

import Foundation
import Testing
@testable import MynahCore

@Suite("Automatic updates: the setting (0.8.4)")
struct AutoUpdateSettingTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("mynah-settings-\(UUID().uuidString)")
            .appendingPathComponent("settings.json")
    }

    @Test("automatic installs are off by default, as Sparkle's own default")
    func offByDefault() {
        #expect(AppSettings().installUpdatesAutomatically == false)
    }

    @Test("a settings file from 0.8.3 (no such key) keeps automatic installs off")
    func oldFileOff() throws {
        let data = Data(#"{"language": "ru"}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(settings.installUpdatesAutomatically == false)
        #expect(settings.language == .ru)
    }

    @Test("turning automatic installs on is saved and survives a restart (and the relaunch after an update)")
    func persists() throws {
        let url = tempFile()
        let store = SettingsStore(fileURL: url)
        var settings = store.settings
        settings.installUpdatesAutomatically = true
        try store.update(settings)
        #expect(SettingsStore(fileURL: url).settings.installUpdatesAutomatically == true)
    }

    @Test("the switch reads «Install updates automatically» / «Устанавливать обновления автоматически»")
    func labels() {
        #expect(L.t(.installUpdatesAutomatically, .en) == "Install updates automatically")
        #expect(L.t(.installUpdatesAutomatically, .ru) == "Устанавливать обновления автоматически")
    }

    @Test("the one-line hint under it says Mynah relaunches itself when it is not dictating")
    func hint() {
        #expect(L.t(.installUpdatesAutomaticallyHint, .en) == "Mynah restarts itself when you're not dictating.")
        #expect(L.t(.installUpdatesAutomaticallyHint, .ru) == "Mynah перезапустится сам, когда вы не диктуете.")
    }
}

@Suite("Automatic updates: when Mynah installs (0.8.4)")
struct AutoInstallTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test("Mynah is idle only with no dictation, no model download and no Mynah window open")
    func idleMeansNothingGoingOn() {
        #expect(AppActivity().isIdle)
        #expect(!AppActivity(dictating: true).isIdle)
        #expect(!AppActivity(downloadingModel: true).isIdle)
        #expect(!AppActivity(windowOpen: true).isIdle)
    }

    @Test("nothing is installed before an update was downloaded")
    func nothingWithoutDownload() {
        var install = AutoInstall()
        #expect(install.tick(.idle, at: at(0)) == .wait)
        #expect(install.tick(.idle, at: at(100)) == .wait)
    }

    @Test("a downloaded update installs once Mynah has been idle for the quiet period, and only once")
    func installsWhenIdle() {
        var install = AutoInstall()
        install.downloaded(version: "0.8.5")
        #expect(install.pending == "0.8.5")
        #expect(install.tick(.idle, at: at(0)) == .wait)
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod - 1)) == .wait)
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod)) == .install("0.8.5"))
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod + 5)) == .wait, "the relaunch is under way")
    }

    @Test("while I am recording or the text is being recognized, polished or pasted, it waits; afterwards it installs")
    func waitsForDictation() {
        var install = AutoInstall()
        install.downloaded(version: "0.8.5")
        let dictating = AppActivity(dictating: true)
        #expect(install.tick(dictating, at: at(0)) == .wait)
        #expect(install.tick(dictating, at: at(600)) == .wait)
        #expect(install.tick(.idle, at: at(601)) == .wait, "the quiet period starts when the dictation ends")
        #expect(install.tick(.idle, at: at(601 + AutoInstall.quietPeriod)) == .install("0.8.5"))
    }

    @Test("a dictation started within the quiet period starts the wait over, so it is never cut")
    func newDictationRestartsWait() {
        var install = AutoInstall()
        install.downloaded(version: "0.8.5")
        #expect(install.tick(.idle, at: at(0)) == .wait)
        #expect(install.tick(AppActivity(dictating: true), at: at(AutoInstall.quietPeriod - 1)) == .wait)
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod)) == .wait)
        #expect(install.tick(.idle, at: at(2 * AutoInstall.quietPeriod)) == .install("0.8.5"))
    }

    @Test("it waits while a model downloads or the Settings or Welcome window is open")
    func waitsForDownloadsAndWindows() {
        var install = AutoInstall()
        install.downloaded(version: "0.8.5")
        #expect(install.tick(AppActivity(downloadingModel: true), at: at(0)) == .wait)
        #expect(install.tick(AppActivity(windowOpen: true), at: at(100)) == .wait)
        #expect(install.tick(.idle, at: at(101)) == .wait)
        #expect(install.tick(.idle, at: at(101 + AutoInstall.quietPeriod)) == .install("0.8.5"))
    }

    @Test("when Mynah did not quit for the install in time, the install failed and is handed back to me")
    func installTimeoutFails() {
        var install = AutoInstall()
        install.downloaded(version: "0.8.5")
        _ = install.tick(.idle, at: at(0))
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod)) == .install("0.8.5"))
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod + AutoInstall.installTimeout - 1)) == .wait)
        #expect(install.tick(.idle, at: at(AutoInstall.quietPeriod + AutoInstall.installTimeout)) == .failed("0.8.5"))
        #expect(install.pending == nil)
        #expect(install.tick(.idle, at: at(1_000)) == .wait, "no second attempt by itself")
    }

    @Test("an error from the updater fails the waiting update; with nothing waiting there is nothing to fail")
    func errorFails() {
        var install = AutoInstall()
        #expect(install.fail() == nil)
        install.downloaded(version: "0.8.5")
        #expect(install.fail() == "0.8.5")
        #expect(install.pending == nil)
    }

    @Test("turning the switch off while an update waits hands that update back to me")
    func switchOffHandsBack() {
        var install = AutoInstall()
        install.downloaded(version: "0.8.5")
        #expect(install.cancel() == "0.8.5")
        #expect(install.pending == nil)
        #expect(install.tick(.idle, at: at(1_000)) == .wait)
    }
}

@Suite("Automatic updates: dot and menu item (0.8.4)")
struct AutoUpdateNoticeTests {
    @Test("an update that installs itself shows no dot and no «⬆︎ Update to …» item")
    func noDotWhileInstallingItself() {
        var notice = UpdateNotice()
        notice.autoInstallPending(version: "0.8.5")
        #expect(!notice.showsDot)
        #expect(notice.version == nil)
        let items = StatusMenu.items(StatusMenu.Input(status: "Ready", update: notice.version), .en)
        #expect(!items.contains(.action(.update)))
    }

    @Test("an update found earlier (dot shown) that is then downloaded to install itself loses its dot")
    func earlierDotGoes() {
        var notice = UpdateNotice()
        notice.updateFound(version: "0.8.5", shownBySparkle: false)
        notice.autoInstallPending(version: "0.8.5")
        #expect(!notice.showsDot)
    }

    @Test("when the automatic install fails, the dot and «⬆︎ Update to 0.8.5…» (in place of «Check for Updates…») come back",
          arguments: AppLanguage.allCases)
    func failureBringsDotBack(_ lang: AppLanguage) {
        var notice = UpdateNotice()
        notice.autoInstallPending(version: "0.8.5")
        notice.autoInstallFailed(version: "0.8.5")
        #expect(notice.showsDot)
        #expect(notice.version == "0.8.5")
        let items = StatusMenu.items(StatusMenu.Input(status: "Ready", update: notice.version), lang)
        #expect(items.contains(.action(.update)))
        #expect(!items.contains(.action(.checkForUpdates)))
    }
}

@Suite("Automatic updates: after the relaunch (0.8.4)")
struct AutoInstallOutcomeTests {
    @Test("no automatic install was attempted: nothing to report")
    func noAttempt() {
        #expect(AutoInstallOutcome(attempted: nil, running: "0.8.4") == nil)
    }

    @Test("running the version that was being installed: it installed")
    func installed() {
        #expect(AutoInstallOutcome(attempted: "0.8.5", running: "0.8.5") == .installed("0.8.5"))
    }

    @Test("still running an older version: the install failed, so the dot comes back for it")
    func failed() {
        #expect(AutoInstallOutcome(attempted: "0.8.5", running: "0.8.4") == .failed("0.8.5"))
        #expect(AutoInstallOutcome(attempted: "0.8.10", running: "0.8.9") == .failed("0.8.10"))
    }

    @Test("running a newer version (installed another way meanwhile): nothing failed")
    func newer() {
        #expect(AutoInstallOutcome(attempted: "0.8.9", running: "0.8.10") == .installed("0.8.9"))
    }
}
