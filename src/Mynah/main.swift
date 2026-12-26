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
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)  // menu-bar only, no Dock icon
    app.run()
}
