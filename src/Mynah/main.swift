// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if DEBUG
    if let folder = ProcessInfo.processInfo.environment["MYNAH_SNAPSHOTS"] {
        app.setActivationPolicy(.prohibited)  // no Dock icon, no menu bar item, no window shown
        Snapshots.render(to: folder)
        exit(0)
    }
    if let seconds = ProcessInfo.processInfo.environment["MYNAH_UPDATE_PROBE"].flatMap(TimeInterval.init) {
        app.setActivationPolicy(.prohibited)  // no Dock icon, no menu bar item
        Updater.probe(seconds: seconds)
    }
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)  // menu-bar only, no Dock icon
    app.run()
}
