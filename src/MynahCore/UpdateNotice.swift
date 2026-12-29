// SPDX-License-Identifier: GPL-3.0-or-later

/// An update a scheduled check found, shown by Mynah itself as a gentle reminder (0.8.0, R54): a dot on the menu-bar
/// icon and «⬆︎ Update to <version>…» in place of «Check for Updates…» (0.8.7). Sparkle's own window for a scheduled
/// check would open behind other windows (Mynah is a menu-bar app), so it never opens by itself; clicking the menu
/// item brings it up.
/// The app feeds this from Sparkle's standard user driver delegate.
public struct UpdateNotice: Equatable, Sendable {
    /// Answer to `standardUserDriverShouldHandleShowingScheduledUpdate`: Mynah shows scheduled updates itself.
    public static let sparkleShowsScheduledUpdates = false

    /// The version waiting for the user (nil: nothing to show).
    public private(set) var version: String?
    public var showsDot: Bool { version != nil }
    /// The downloaded version waiting for Mynah to be idle to install itself (0.8.7): «⬆︎ … will install automatically…», no dot.
    public private(set) var installing: String?

    public init() {}

    /// `standardUserDriverWillHandleShowingUpdate`: a scheduled check found `version`. When Sparkle shows it itself
    /// («Check for Updates…»), its window is already in front, so there is nothing for Mynah to show.
    public mutating func updateFound(version: String, shownBySparkle: Bool) {
        self.version = shownBySparkle ? nil : version
    }

    /// `standardUserDriverWillFinishUpdateSession`: installed, skipped or Remind Me Later. After Remind Me Later the
    /// next scheduled check finds the update again and calls `updateFound`. A waiting automatic install stays: Mynah
    /// still installs it when idle (an install relaunches Mynah, so nothing is left over).
    public mutating func sessionFinished() {
        version = nil
    }


    /// «Install updates automatically» (0.8.4): `version` was downloaded and installs itself when Mynah is idle, so
    /// there is no dot (a dot from an earlier reminder for it goes away), and the menu says it will install automatically.
    public mutating func autoInstallPending(version: String) {
        self.version = nil
        installing = version
    }

    /// The automatic install of `version` failed (or the switch was turned off while it waited): the dot and the item
    /// come back, so the user can install it by hand.
    public mutating func autoInstallFailed(version: String) {
        self.version = version
        installing = nil
    }
}
