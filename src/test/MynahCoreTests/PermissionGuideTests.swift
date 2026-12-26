// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.3, R42): when the Welcome window sends me to System Settings for Accessibility (or for
// the Microphone after I denied it), a small Mynah panel appears right next to the System Settings window.
// It shows a mini picture of Privacy & Security → Accessibility (or → Microphone) with the Mynah row
// highlighted and an animated pointer on its switch, plus one or two lines of text with the exact English
// macOS names. For Accessibility it also says what to do if Mynah is not in the list: click «+» or drag
// the Mynah icon from the panel into the list. The panel sticks to the System Settings window and follows
// it when I move it; if that window cannot be found the panel sits in the middle of the screen. It never
// takes the keyboard focus. As soon as the permission is granted it shows a short ✅ and closes by
// itself, and the Welcome window comes back to the front; I can also close it with its ✕.

import CoreGraphics
import Foundation
import Testing
@testable import MynahCore

@Suite("Permission guide next to System Settings")
struct PermissionGuideTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    // MARK: when it shows and hides

    @Test("opening System Settings from Welcome shows the guide at once")
    func showsWhenOpened() {
        var g = PermissionGuideState()
        #expect(!g.isVisible)
        g.openedSettings(for: .accessibility)
        #expect(g.isVisible)
        #expect(g.permission == .accessibility)
        #expect(!g.showsCheckmark)
    }

    @Test("after «Allow Accessibility» the guide waits and appears only once a System Settings window is open")
    func waitsForSettingsWindow() {
        var g = PermissionGuideState()
        g.requested(.accessibility)
        #expect(!g.isVisible)
        g.tick(granted: false, settingsWindowFound: false, now: t0)
        #expect(!g.isVisible)
        g.tick(granted: false, settingsWindowFound: true, now: t0)
        #expect(g.isVisible)
    }

    @Test("once the permission is granted the guide shows ✅ for a moment, then closes by itself")
    func closesWhenGranted() {
        var g = PermissionGuideState()
        g.openedSettings(for: .microphone)
        g.tick(granted: true, settingsWindowFound: true, now: t0)
        #expect(g.isVisible)
        #expect(g.showsCheckmark)
        #expect(g.justGranted)
        g.tick(granted: true, settingsWindowFound: true, now: t0.addingTimeInterval(PermissionGuideState.grantedHold - 0.1))
        #expect(g.isVisible)
        #expect(!g.justGranted)
        g.tick(granted: true, settingsWindowFound: true, now: t0.addingTimeInterval(PermissionGuideState.grantedHold))
        #expect(!g.isVisible)
    }

    @Test("a permission granted before the guide ever appeared just ends the wait, with no panel")
    func grantedWhileWaiting() {
        var g = PermissionGuideState()
        g.requested(.accessibility)
        g.tick(granted: true, settingsWindowFound: false, now: t0)
        #expect(!g.isVisible)
        g.tick(granted: false, settingsWindowFound: true, now: t0)
        #expect(!g.isVisible)
    }

    @Test("the ✕ closes the guide and it does not come back on its own")
    func closeButton() {
        var g = PermissionGuideState()
        g.openedSettings(for: .accessibility)
        g.close()
        #expect(!g.isVisible)
        g.tick(granted: false, settingsWindowFound: true, now: t0)
        #expect(!g.isVisible)
    }

    @Test("after ✕, asking for Accessibility again does not bring the guide back; «Open System Settings» does")
    func closeHoldsUntilOpenedAgain() {
        var g = PermissionGuideState()
        g.openedSettings(for: .accessibility)
        g.close()
        g.requested(.accessibility)
        g.tick(granted: false, settingsWindowFound: true, now: t0)
        #expect(!g.isVisible)
        g.openedSettings(for: .accessibility)
        #expect(g.isVisible)
    }

    @Test("when System Settings is closed, minimised or on another Space, the guide hides and comes back with the window")
    func followsWindowAway() {
        var g = PermissionGuideState()
        g.openedSettings(for: .accessibility)
        g.tick(granted: false, settingsWindowFound: true, now: t0)
        g.tick(granted: false, settingsWindowFound: false, now: t0)
        #expect(!g.isVisible)
        g.tick(granted: false, settingsWindowFound: true, now: t0.addingTimeInterval(5))
        #expect(g.isVisible)
    }

    @Test("right after «Open System Settings» the guide stays (centred) until the System Settings window shows up")
    func staysWhileSettingsOpens() {
        var g = PermissionGuideState()
        g.openedSettings(for: .accessibility)
        g.tick(granted: false, settingsWindowFound: false, now: t0)
        #expect(g.isVisible)
    }

    @Test("a guide waiting for System Settings gives up after 10 minutes")
    func waitingExpires() {
        var g = PermissionGuideState()
        g.requested(.accessibility)
        g.tick(granted: false, settingsWindowFound: false, now: t0)
        g.tick(granted: false, settingsWindowFound: false, now: t0.addingTimeInterval(PermissionGuideState.waitLimit))
        #expect(g.phase == .hidden)
        g.tick(granted: false, settingsWindowFound: true, now: t0.addingTimeInterval(PermissionGuideState.waitLimit + 1))
        #expect(!g.isVisible)
    }

    // MARK: where it sits

    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1100)
    private let panel = CGSize(width: 320, height: 260)

    @Test("the guide sticks to the right edge of the System Settings window, top-aligned")
    func rightOfWindow() {
        let window = CGRect(x: 300, y: 200, width: 700, height: 600)
        let f = PermissionGuide.panelFrame(size: panel, settingsWindow: window, screen: screen)
        #expect(f == CGRect(x: 1012, y: 540, width: 320, height: 260))
    }

    @Test("when there is no room on the right, the guide sticks to the left edge")
    func leftOfWindow() {
        let window = CGRect(x: 1000, y: 200, width: 700, height: 600)
        let f = PermissionGuide.panelFrame(size: panel, settingsWindow: window, screen: screen)
        #expect(f == CGRect(x: 1000 - 12 - 320, y: 540, width: 320, height: 260))
    }

    @Test("when there is no room on either side, the guide stays on screen over the window's right edge")
    func noRoom() {
        let window = CGRect(x: 100, y: 100, width: 1650, height: 900)
        let f = PermissionGuide.panelFrame(size: panel, settingsWindow: window, screen: screen)
        #expect(f.maxX <= screen.maxX)
        #expect(f.minX >= screen.minX)
        #expect(f.minY >= screen.minY && f.maxY <= screen.maxY)
    }

    @Test("a window near the top or bottom never pushes the guide off screen")
    func clampedVertically() {
        let window = CGRect(x: 300, y: 0, width: 700, height: 150)
        let f = PermissionGuide.panelFrame(size: panel, settingsWindow: window, screen: screen)
        #expect(f.minY == screen.minY)
    }

    @Test("without a System Settings window the guide is centred on the screen")
    func centred() {
        let f = PermissionGuide.panelFrame(size: panel, settingsWindow: nil, screen: screen)
        #expect(f == CGRect(x: 740, y: 420, width: 320, height: 260))
    }

    @Test("window bounds from the window list (top-left origin) are turned into screen coordinates (bottom-left)")
    func coordinates() {
        let cg = CGRect(x: 300, y: 100, width: 700, height: 600)
        #expect(PermissionGuide.appKitRect(fromWindowList: cg, mainScreenHeight: 1100)
            == CGRect(x: 300, y: 400, width: 700, height: 600))
    }

    @Test("the System Settings window is the largest normal window of com.apple.systempreferences")
    func findsSettingsWindow() {
        let windows = [
            GuideWindow(ownerBundleID: "com.apple.finder", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1500, height: 900)),
            GuideWindow(ownerBundleID: "com.apple.systempreferences", layer: 0, bounds: CGRect(x: 10, y: 10, width: 300, height: 200)),
            GuideWindow(ownerBundleID: "com.apple.systempreferences", layer: 0, bounds: CGRect(x: 50, y: 50, width: 700, height: 600)),
            GuideWindow(ownerBundleID: "com.apple.systempreferences", layer: 25, bounds: CGRect(x: 0, y: 0, width: 2000, height: 30)),
        ]
        #expect(PermissionGuide.settingsWindow(in: windows) == CGRect(x: 50, y: 50, width: 700, height: 600))
        #expect(PermissionGuide.settingsWindow(in: Array(windows.prefix(1))) == nil)
    }

    // MARK: what it says

    @Test("the guide uses the exact English macOS names in both languages and explains «+» and dragging for Accessibility")
    func texts() {
        #expect(PermissionGuide.title(.accessibility, .en) == "Turn on Mynah in Privacy & Security → Accessibility")
        #expect(PermissionGuide.title(.accessibility, .ru) == "Включите Mynah в Privacy & Security → Accessibility")
        #expect(PermissionGuide.title(.microphone, .en) == "Turn on Mynah in Privacy & Security → Microphone")
        #expect(PermissionGuide.title(.microphone, .ru) == "Включите Mynah в Privacy & Security → Microphone")
        #expect(PermissionGuide.notInList(.accessibility, .en)
            == "Not in the list? Click + below it, or drag this icon into the list.")
        #expect(PermissionGuide.notInList(.accessibility, .ru)
            == "Нет в списке? Нажмите + под ним или перетащите эту иконку в список.")
        #expect(PermissionGuide.notInList(.microphone, .en) == nil)
        #expect(PermissionGuide.pane(.accessibility) == "Accessibility")
        #expect(PermissionGuide.pane(.microphone) == "Microphone")
    }
}
