// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// The permission the guide next to System Settings is about (R42, 0.7.3).
public enum GuidePermission: Sendable { case microphone, accessibility }

/// A window from the on-screen window list (`CGWindowListCopyWindowInfo`; bounds need no Screen Recording).
public struct GuideWindow: Equatable, Sendable {
    public var ownerBundleID: String?
    public var layer: Int
    /// Window-list coordinates: origin at the top left of the main screen, y down.
    public var bounds: CGRect

    public init(ownerBundleID: String?, layer: Int, bounds: CGRect) {
        self.ownerBundleID = ownerBundleID
        self.layer = layer
        self.bounds = bounds
    }
}

/// Where the guide panel sits and what it says. Pure geometry and text; the panel lives in the app.
public enum PermissionGuide {
    public static let settingsBundleID = "com.apple.systempreferences"
    /// Space between the System Settings window and the panel.
    public static let gap: CGFloat = 12

    /// The System Settings window: its largest normal (layer 0) window.
    public static func settingsWindow(in windows: [GuideWindow]) -> CGRect? {
        windows.filter { $0.ownerBundleID == settingsBundleID && $0.layer == 0 }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }?.bounds
    }

    /// Window-list bounds (top-left origin) → AppKit screen coordinates (bottom-left origin of the main screen).
    public static func appKitRect(fromWindowList rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The panel's frame (AppKit coordinates): against the right edge of the System Settings window, top-aligned;
    /// on its left edge when the right side has no room; kept on `screen` (its visible frame) either way.
    /// Without a window: centred on `screen`.
    public static func panelFrame(size: CGSize, settingsWindow window: CGRect?, screen: CGRect) -> CGRect {
        guard let window else {
            return CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                          width: size.width, height: size.height)
        }
        var x = window.maxX + gap
        if x + size.width > screen.maxX {
            let left = window.minX - gap - size.width
            x = left >= screen.minX ? left : screen.maxX - size.width
        }
        x = max(screen.minX, x)
        let y = min(max(window.maxY - size.height, screen.minY), screen.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The System Settings pane, by its exact English name (the owner's macOS UI language; kept in Russian too).
    public static func pane(_ permission: GuidePermission) -> String {
        permission == .accessibility ? "Accessibility" : "Microphone"
    }

    public static func title(_ permission: GuidePermission, _ language: AppLanguage) -> String {
        L.f(.guideTitle, language, pane(permission))
    }

    /// Only Accessibility has «+» (Microphone lists only apps that asked, and Mynah has).
    public static func notInList(_ permission: GuidePermission, _ language: AppLanguage) -> String? {
        permission == .accessibility ? L.t(.guideNotInList, language) : nil
    }
}

/// When the guide is shown: at once when Welcome opens System Settings (centred until its window shows up); after
/// «Allow Accessibility» (macOS's own alert may open System Settings) only once a System Settings window is on
/// screen. When that window goes away (closed, minimised, another Space) the guide hides and waits for it, at most
/// `waitLimit`. Granted → a short ✅, then
/// hidden. The ✕ hides it for good (until Welcome opens System Settings again).
public struct PermissionGuideState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case hidden, waitingForSettings, guiding, granted(at: Date) }

    public static let grantedHold: TimeInterval = 1.5
    /// Waiting for a System Settings window gives up after this long.
    public static let waitLimit: TimeInterval = 600

    public private(set) var permission: GuidePermission?
    public private(set) var phase: Phase = .hidden
    /// True for the one tick on which the permission became granted (the app brings Welcome to the front).
    public private(set) var justGranted = false
    /// The System Settings window was on screen since the guide appeared: when it goes, the guide goes too.
    private var sawWindow = false
    private var waitingSince: Date?
    /// ✕ was clicked: only Welcome's «Open System Settings» shows the guide again.
    private var dismissed = false

    public init() {}

    public var isVisible: Bool {
        switch phase {
        case .guiding, .granted: return true
        case .hidden, .waitingForSettings: return false
        }
    }

    public var showsCheckmark: Bool {
        if case .granted = phase { return true }
        return false
    }

    /// Welcome's «Open System Settings».
    public mutating func openedSettings(for permission: GuidePermission) {
        self.permission = permission
        phase = .guiding
        sawWindow = false
        dismissed = false
    }

    /// «Allow Accessibility»: wait for System Settings to open.
    public mutating func requested(_ permission: GuidePermission) {
        guard phase != .guiding, !dismissed else { return }
        self.permission = permission
        phase = .waitingForSettings
        waitingSince = nil
    }

    public mutating func close() {
        phase = .hidden
        dismissed = true
    }

    /// Called about twice a second while not hidden.
    public mutating func tick(granted: Bool, settingsWindowFound: Bool, now: Date) {
        justGranted = false
        switch phase {
        case .hidden:
            break
        case .waitingForSettings:
            let since = waitingSince ?? now
            waitingSince = since
            if granted || now.timeIntervalSince(since) >= Self.waitLimit {
                phase = .hidden
            } else if settingsWindowFound {
                phase = .guiding
                sawWindow = true
            }
        case .guiding:
            if granted {
                phase = .granted(at: now)
                justGranted = true
            } else if settingsWindowFound {
                sawWindow = true
            } else if sawWindow {  // closed, minimised or on another Space: hide until it is back
                phase = .waitingForSettings
                waitingSince = now
            }
        case .granted(let at):
            if now.timeIntervalSince(at) >= Self.grantedHold { phase = .hidden }
        }
    }
}
