// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// What Mynah is doing, as far as an automatic update cares (0.8.4, R54): it relaunches only when nothing is going on.
public struct AppActivity: Equatable, Sendable {
    /// Recording, or the text being recognized, polished or pasted.
    public var dictating: Bool
    /// The speech or the polish model downloading or loading.
    public var downloadingModel: Bool
    /// Settings or Welcome on screen: the user is working with Mynah.
    public var windowOpen: Bool

    public static let idle = AppActivity()

    public init(dictating: Bool = false, downloadingModel: Bool = false, windowOpen: Bool = false) {
        self.dictating = dictating
        self.downloadingModel = downloadingModel
        self.windowOpen = windowOpen
    }

    public var isIdle: Bool { !dictating && !downloadingModel && !windowOpen }
}

/// «Install updates automatically» (0.8.4, R54): Sparkle has downloaded an update in the background; Mynah installs it
/// and relaunches once it has been idle for `quietPeriod` (a menu-bar app is almost never quit, so waiting for a quit
/// is not enough). The app calls `tick` every few seconds while an update waits.
public struct AutoInstall: Equatable, Sendable {
    /// Idle this long before relaunching: a dictation started right after the previous one is never cut.
    public static let quietPeriod: TimeInterval = 10
    /// Sparkle quits Mynah to install; still running this long after asking means the install failed.
    public static let installTimeout: TimeInterval = 60

    public enum Step: Equatable, Sendable { case wait, install(String), failed(String) }

    /// The downloaded version waiting to be installed.
    public private(set) var pending: String?
    private var idleSince: Date?
    private var installStarted: Date?

    public init() {}

    public mutating func downloaded(version: String) {
        pending = version
        idleSince = nil
        installStarted = nil
    }

    public mutating func tick(_ activity: AppActivity, at now: Date) -> Step {
        guard let version = pending else { return .wait }
        if let installStarted {
            guard now.timeIntervalSince(installStarted) >= Self.installTimeout else { return .wait }
            _ = fail()
            return .failed(version)
        }
        guard activity.isIdle else {
            idleSince = nil
            return .wait
        }
        let since = idleSince ?? now
        idleSince = since
        guard now.timeIntervalSince(since) >= Self.quietPeriod else { return .wait }
        installStarted = now
        return .install(version)
    }

    /// The updater reported an error: the waiting update is handed back to the user (dot + menu item).
    public mutating func fail() -> String? { cancel() }

    /// The switch was turned off: the waiting update is handed back to the user.
    public mutating func cancel() -> String? {
        defer { self = AutoInstall() }
        return pending
    }
}

/// At launch: did the automatic install Mynah started before relaunching succeed? (0.8.4)
public enum AutoInstallOutcome: Equatable, Sendable {
    case installed(String), failed(String)

    /// nil when no automatic install was attempted.
    public init?(attempted: String?, running: String) {
        guard let attempted else { return nil }
        let older = running.compare(attempted, options: .numeric) == .orderedAscending
        self = older ? .failed(attempted) : .installed(attempted)
    }
}
