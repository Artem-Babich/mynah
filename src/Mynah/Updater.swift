// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Sparkle

/// Self-update via Sparkle 2 (R54, R55). Feed, public key, daily automatic checks and
/// "always ask before installing" come from Info.plist (SU* keys); this only starts the updater
/// and backs the «Check for Updates…» menu item with Sparkle's standard windows.
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController!

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        // A menu-bar app is not active, so bring Sparkle's window to the front.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(sender)
    }

    // Menu-bar app: let Sparkle show scheduled update alerts itself, without the
    // "background app does not implement gentle reminders" warning.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
}
