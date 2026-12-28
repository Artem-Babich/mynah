// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import MynahCore
import Sparkle

/// Self-update via Sparkle 2 (R54, R55). Feed, public key, hourly automatic checks and "always ask before installing"
/// come from Info.plist (SU* keys); this starts the updater, also checks at every launch, backs «Check for Updates…»
/// with Sparkle's standard windows and shows updates found by scheduled checks as gentle reminders (0.8.0): Sparkle's
/// window would open behind other windows of a menu-bar app, so instead a dot on the icon and a menu item, which
/// brings up Sparkle's window for that update.
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController!
    /// The dot and the menu item; `onNoticeChange` redraws the icon.
    private(set) var notice = UpdateNotice() {
        didSet { if notice != oldValue { onNoticeChange?() } }
    }
    var onNoticeChange: (() -> Void)?

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        // Sparkle checks on its own only when the last check is over an hour old (and never on the very first launch);
        // Mynah checks at every launch too. Sparkle's advice: right after starting, only while automatic checks are on.
        let updater = controller.updater
        if updater.automaticallyChecksForUpdates { updater.checkForUpdatesInBackground() }
    }

    /// «Check for Updates…» and «⬆︎ Update available: …»: an update a scheduled check found is brought up in focus.
    @objc func checkForUpdates(_ sender: Any?) {
        // A menu-bar app is not active, so bring Sparkle's window to the front.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(sender)
    }

    // MARK: gentle reminders (https://sparkle-project.org/documentation/gentle-reminders)

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        UpdateNotice.sparkleShowsScheduledUpdates
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        let version = update.displayVersionString
        let userInitiated = state.userInitiated
        MainActor.assumeIsolated {
            Log.info("update \(version) found (\(userInitiated ? "manual check" : "scheduled check"), " +
                     "\(handleShowingUpdate ? "Sparkle's window" : "dot + menu item"))")
            notice.updateFound(version: version, shownBySparkle: handleShowingUpdate)
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            if let version = notice.version { Log.info("update \(version) session finished") }
            notice.sessionFinished()
        }
    }
}

#if DEBUG
extension Updater {
    /// Debug builds only: `MYNAH_UPDATE_PROBE=1 <Mynah.app>/Contents/MacOS/Mynah` starts the real updater (feed from the
    /// bundle's Info.plist), waits up to `MYNAH_UPDATE_PROBE` seconds for the launch check, prints what Mynah would show
    /// (dot, menu items in English and Russian) and whether any window opened, then quits: 0 = notice shown, 1 = none.
    static func probe(seconds: TimeInterval) -> Never {
        let updater = Updater()
        let deadline = Date().addingTimeInterval(seconds)
        while updater.notice.version == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(3))  // would Sparkle open a window after all?
        print("dot: \(updater.notice.showsDot), version: \(updater.notice.version ?? "none")")
        for lang in AppLanguage.allCases {
            let items = StatusMenu.items(StatusMenu.Input(status: "Ready", update: updater.notice.version), lang)
            if case .action(let action) = items[1] { print("menu[1] \(lang.rawValue): \(action.title(lang, version: updater.notice.version))") }
        }
        print("visible windows: \(NSApp.windows.filter(\.isVisible).map { $0.title.isEmpty ? "\(type(of: $0))" : $0.title })")
        exit(updater.notice.showsDot ? 0 : 1)
    }
}
#endif
