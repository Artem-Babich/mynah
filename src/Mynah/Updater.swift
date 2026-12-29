// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import MynahCore
import Sparkle

/// Self-update via Sparkle 2 (R54, R55). Feed, public key and hourly automatic checks come from Info.plist (SU* keys);
/// this starts the updater, also checks at every launch, backs «Check for Updates…» with Sparkle's standard windows and
/// shows updates found by scheduled checks as gentle reminders (0.8.0): Sparkle's window would open behind other
/// windows of a menu-bar app, so instead a dot on the icon and a menu item, which brings up Sparkle's window for that
/// update. With «Install updates automatically» on (0.8.4) Sparkle downloads the update in the background and Mynah
/// installs it and relaunches once it is idle (`AutoInstall`), with no Sparkle window and no dot.
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController!
    /// The dot and the menu item; `onNoticeChange` redraws the icon.
    private(set) var notice = UpdateNotice() {
        didSet { if notice != oldValue { onNoticeChange?() } }
    }
    var onNoticeChange: (() -> Void)?
    /// What Mynah is doing right now (set by the app): an automatic install waits until it is idle.
    var activity: () -> AppActivity = { .idle }

    private var autoInstall = AutoInstall()
    /// The update Sparkle downloaded and handed over (`willInstallUpdateOnQuit`), kept while the switch is off so
    /// turning it back on resumes it; Sparkle installs it at quit in any case.
    private var downloaded: (version: String, install: () -> Void)?
    /// The version the latest check found (for an error before the download is handed over).
    private var found: String?
    private var ticker: Timer?
    /// The version an automatic install was started for, checked at the next launch (`AutoInstallOutcome`).
    private static let attemptKey = "MynahAutoInstallAttempt"

    init(installsAutomatically: Bool) {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        let updater = controller.updater
        updater.automaticallyDownloadsUpdates = installsAutomatically
        reportLastAutoInstall()
        // Sparkle checks on its own only when the last check is over an hour old (and never on the very first launch);
        // Mynah checks at every launch too. Sparkle's advice: right after starting, only while automatic checks are on.
        if updater.automaticallyChecksForUpdates { updater.checkForUpdatesInBackground() }
    }

    /// The «Install updates automatically» switch. Off with an update waiting: the dot and the item show it instead.
    func setInstallsAutomatically(_ on: Bool) {
        controller.updater.automaticallyDownloadsUpdates = on
        Log.info("install updates automatically: \(on ? "on" : "off")")
        if on, let downloaded, autoInstall.pending == nil {
            startWaiting(for: downloaded.version)
        } else if !on, let version = autoInstall.cancel() {
            stopTicker()
            notice.autoInstallFailed(version: version)
        }
    }

    /// «Check for Updates…» and the update items in its place (0.8.7): an update Mynah knows about is brought up in focus.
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

    // MARK: automatic install (0.8.4, R54)

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { found = version }
    }

    nonisolated func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        let version = item.displayVersionString
        return MainActor.assumeIsolated {
            downloaded = (version, immediateInstallHandler)
            guard controller.updater.automaticallyDownloadsUpdates else { return false }
            Log.info("update \(version) downloaded, installs when Mynah is idle")
            startWaiting(for: version)
            return true  // Mynah calls immediateInstallHandler itself, once idle
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        let version = item.displayVersionString
        let message = "\(error)"
        MainActor.assumeIsolated { Log.info("update \(version) download failed: \(message)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let error = error as NSError
        let message = "\(error.domain) \(error.code): \(error.localizedDescription)"
        let noUpdate = error.domain == SUSparkleErrorDomain && error.code == Int(SUError.noUpdateError.rawValue)
        MainActor.assumeIsolated {
            guard !noUpdate else { return }
            Log.info("update error: \(message)")
            // An update that was to install itself is handed back to the user (dot + menu item).
            let automatic = controller.updater.automaticallyDownloadsUpdates
            if let version = autoInstall.fail() ?? (automatic ? found : nil) {
                stopTicker()
                notice.autoInstallFailed(version: version)
            }
        }
    }

    nonisolated func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?
    ) {
        MainActor.assumeIsolated { found = nil }  // after didAbortWithError: a later error is not about this version
    }

    private func startWaiting(for version: String) {
        autoInstall.downloaded(version: version)
        notice.autoInstallPending(version: version)
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
    }

    private func tick() {
        switch autoInstall.tick(activity(), at: Date()) {
        case .wait: break
        case .install(let version):
            Log.info("installing \(version) (idle)")
            UserDefaults.standard.set(version, forKey: Self.attemptKey)
            downloaded?.install()  // Sparkle quits Mynah, installs and relaunches it
        case .failed(let version):
            Log.info("update \(version) install failed: Mynah was not relaunched within " +
                     "\(Int(AutoInstall.installTimeout)) s")
            UserDefaults.standard.removeObject(forKey: Self.attemptKey)
            stopTicker()
            notice.autoInstallFailed(version: version)
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    /// At launch: log how the automatic install started before the relaunch went; a failed one gets the dot back.
    private func reportLastAutoInstall() {
        let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let attempted = UserDefaults.standard.string(forKey: Self.attemptKey)
        UserDefaults.standard.removeObject(forKey: Self.attemptKey)
        switch AutoInstallOutcome(attempted: attempted, running: running) {
        case nil: break
        case .installed(let version): Log.info("update \(version) installed automatically")
        case .failed(let version):
            Log.info("update \(version) install failed: still running \(running) after the relaunch")
            notice.autoInstallFailed(version: version)
        }
    }
}

#if DEBUG
extension Updater {
    /// Debug builds only: `MYNAH_UPDATE_PROBE=1 <Mynah.app>/Contents/MacOS/Mynah` starts the real updater (feed from the
    /// bundle's Info.plist), waits up to `MYNAH_UPDATE_PROBE` seconds for the launch check, prints what Mynah would show
    /// (dot, menu items in English and Russian) and whether any window opened, then quits: 0 = notice shown, 1 = none.
    static func probe(seconds: TimeInterval) -> Never {
        if ProcessInfo.processInfo.environment["MYNAH_UPDATE_PROBE_AUTO"] == "1" { autoProbe(seconds: seconds) }
        let updater = Updater(installsAutomatically: false)
        let deadline = Date().addingTimeInterval(seconds)
        while updater.notice.version == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(3))  // would Sparkle open a window after all?
        print("dot: \(updater.notice.showsDot), version: \(updater.notice.version ?? "none")")
        for lang in AppLanguage.allCases {
            let items = StatusMenu.items(StatusMenu.Input(status: "Ready", update: updater.notice.version), lang)
            if items.contains(.action(.update)) {
                print("menu \(lang.rawValue): \(StatusMenu.Action.update.title(lang, version: updater.notice.version))")
            }
        }
        print("visible windows: \(NSApp.windows.filter(\.isVisible).map { $0.title.isEmpty ? "\(type(of: $0))" : $0.title })")
        exit(updater.notice.showsDot ? 0 : 1)
    }

    /// `MYNAH_UPDATE_PROBE_AUTO=1` too: «Install updates automatically» on. Mynah is "dictating" for the first
    /// `MYNAH_UPDATE_PROBE_BUSY` seconds (default 0), then idle; prints each step and the visible windows every 2 s.
    /// Success: Sparkle quits this process to install (the log says «installing X (idle)»); exit 1 = never installed.
    private static func autoProbe(seconds: TimeInterval) -> Never {
        let start = Date()
        let busy = ProcessInfo.processInfo.environment["MYNAH_UPDATE_PROBE_BUSY"].flatMap(TimeInterval.init) ?? 0
        let updater = Updater(installsAutomatically: true)
        updater.activity = { AppActivity(dictating: Date().timeIntervalSince(start) < busy) }
        var last = ""
        // NSApp runs as in the app: Sparkle's install handler quits through NSApp.terminate.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let windows = NSApp.windows.filter(\.isVisible).map { $0.title.isEmpty ? "\(type(of: $0))" : $0.title }
                let line = "dictating: \(updater.activity().dictating), waiting: \(updater.autoInstall.pending ?? "none"), " +
                    "dot: \(updater.notice.version ?? "none"), visible windows: \(windows)"
                if line != last {  // also to the log: launched via `open` (LSEnvironment) there is no stdout
                    print(String(format: "%5.1fs ", Date().timeIntervalSince(start)) + line)
                    Log.info("probe: " + line)
                }
                last = line
                guard Date().timeIntervalSince(start) >= seconds else { return }
                print("not installed within \(Int(seconds)) s")
                Log.info("probe: not installed within \(Int(seconds)) s")
                exit(1)
            }
        }
        NSApp.run()
        exit(0)  // quit by Sparkle to install
    }
}
#endif
