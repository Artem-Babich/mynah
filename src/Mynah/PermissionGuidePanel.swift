// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import AppKit
import MynahCore
import SwiftUI

/// The guide next to System Settings (R42, 0.7.3): a floating panel that never takes the focus, with a mini
/// picture of Privacy & Security → Accessibility / Microphone, the Mynah row highlighted and a pointer on its
/// switch. It sticks to the System Settings window (found twice a second in the window list — bounds need no
/// Screen Recording), closes itself with a short ✅ once the permission is granted, and has a ✕.
@MainActor
final class PermissionGuideController {
    private var state = PermissionGuideState()
    private var panel: NSPanel?
    private var timer: Timer?
    private let content = GuideContent()
    /// The permission was granted while the guide was shown: Welcome comes back to the front.
    var onGranted: (() -> Void)?

    /// Welcome's «Open System Settings».
    func openedSettings(for permission: GuidePermission) {
        state.openedSettings(for: permission)
        startPolling()
    }

    /// «Allow Accessibility»: macOS's own alert may open System Settings; the guide appears when it does.
    func requested(_ permission: GuidePermission) {
        state.requested(permission)
        startPolling()
    }

    private func startPolling() {
        tick()
        guard timer == nil, state.phase != .hidden else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let permission = state.permission else { return }
        let window = Self.settingsWindowFrame()
        state.tick(granted: Self.isGranted(permission), settingsWindowFound: window != nil, now: Date())
        if state.justGranted {
            Log.info("permission guide: \(permission) granted")
            onGranted?()
        }
        if state.isVisible {
            show(permission, near: window)
        } else {
            panel?.orderOut(nil)
        }
        if state.phase == .hidden {
            timer?.invalidate()
            timer = nil
        }
    }

    private func close() {
        state.close()
        tick()
    }

    private func show(_ permission: GuidePermission, near window: CGRect?) {
        content.permission = permission
        content.granted = state.showsCheckmark
        content.language = L.current
        let panel = self.panel ?? makePanel()
        let size = panel.contentView?.fittingSize ?? CGSize(width: 340, height: 300)
        let screen = Self.screen(for: window)
        let frame = PermissionGuide.panelFrame(size: size, settingsWindow: window, screen: screen.visibleFrame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible {
            Log.info("permission guide: shown for \(permission) \(window == nil ? "centred" : "next to System Settings")")
            panel.orderFrontRegardless()  // never activates Mynah, so System Settings keeps the focus
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 340, height: 300),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PermissionGuideView(content: content) { [weak self] in self?.close() })
        self.panel = panel
        return panel
    }

    private static func isGranted(_ permission: GuidePermission) -> Bool {
        switch permission {
        case .accessibility: return Paster.isTrusted
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    /// The System Settings window in AppKit coordinates, or nil when it is not on screen.
    private static func settingsWindowFrame() -> CGRect? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: PermissionGuide.settingsBundleID)
            .map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let windows = list.compactMap { info -> GuideWindow? in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
            return GuideWindow(ownerBundleID: pids.contains(pid) ? PermissionGuide.settingsBundleID : nil,
                               layer: info[kCGWindowLayer as String] as? Int ?? 0, bounds: bounds)
        }
        guard let found = PermissionGuide.settingsWindow(in: windows) else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0  // the menu-bar screen holds the origin
        return PermissionGuide.appKitRect(fromWindowList: found, mainScreenHeight: mainHeight)
    }

    private static func screen(for window: CGRect?) -> NSScreen {
        if let window, let s = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) }) {
            return s
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }
}

@MainActor
final class GuideContent: ObservableObject {
    @Published var permission: GuidePermission = .accessibility
    @Published var granted = false
    @Published var language: AppLanguage = .en
}

struct PermissionGuideView: View {
    @ObservedObject var content: GuideContent
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lang: AppLanguage { content.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: GuideIcon.image).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                Text(PermissionGuide.title(content.permission, lang))
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.t(.guideClose, lang))
            }
            ZStack {
                SettingsMiniature(permission: content.permission, granted: content.granted)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L.f(.guidePicture, lang, PermissionGuide.pane(content.permission)))
                if content.granted {
                    VStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
                        Text(L.t(.stepDone, lang)).font(.headline)
                    }
                    .padding(18)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
            }
            if let notInList = PermissionGuide.notInList(content.permission, lang), !content.granted {
                HStack(spacing: 10) {
                    // Drag source: the app bundle, so it can be dropped straight into the Accessibility list.
                    Image(nsImage: GuideIcon.image).resizable().frame(width: 36, height: 36)
                        .onDrag { NSItemProvider(contentsOf: Bundle.main.bundleURL) ?? NSItemProvider() }
                        .help("Mynah.app")
                        .accessibilityLabel("Mynah.app")
                    Text(notInList).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor.opacity(0.6), lineWidth: 1.5))
        .animation(.easeOut(duration: 0.25), value: content.granted)
    }
}

/// A simplified System Settings window: sidebar with Privacy & Security selected, the pane's list with the Mynah
/// row highlighted, and a pointer moving onto its switch (still when Reduce Motion is on).
private struct SettingsMiniature: View {
    let permission: GuidePermission
    let granted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointerAtSwitch = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.8)).frame(width: 7, height: 7) }
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    sidebarRow("gearshape", "General", selected: false)
                    sidebarRow("hand.raised.fill", "Privacy & Security", selected: true)
                    sidebarRow("bell.badge", "Notifications", selected: false)
                }
                .frame(width: 112, alignment: .leading)
                .padding(.horizontal, 6)
                VStack(alignment: .leading, spacing: 6) {
                    Text("‹  \(PermissionGuide.pane(permission))").font(.system(size: 10, weight: .semibold))
                    VStack(spacing: 0) {
                        appRow(name: "Other app", on: true, highlighted: false)
                        Divider()
                        appRow(name: "Mynah", on: granted, highlighted: true)
                    }
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                    if permission == .accessibility {
                        HStack(spacing: 0) {
                            Text("+").frame(width: 16)
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.accentColor, lineWidth: 1.2))
                            Text("−").frame(width: 16).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 10, weight: .semibold))
                    }
                }
                .padding(.trailing, 8)
            }
            .padding(.bottom, 8)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
        .overlay(alignment: .topLeading) { pointer }
        .onAppear {
            guard !reduceMotion else { pointerAtSwitch = true; return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pointerAtSwitch = true }
        }
    }

    /// Ends on the Mynah row's switch (its position in this fixed-size miniature).
    private var pointer: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.primary)
            .shadow(radius: 1)
            .offset(x: pointerAtSwitch ? 280 : 210, y: pointerAtSwitch ? 74 : 104)
            .opacity(granted ? 0 : 1)
            .allowsHitTesting(false)
    }

    private func sidebarRow(_ symbol: String, _ title: String, selected: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 8))
            Text(title).font(.system(size: 9.5)).lineLimit(1)
        }
        .padding(.horizontal, 5).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(selected ? Color.white : Color.secondary)
        .background(RoundedRectangle(cornerRadius: 4).fill(selected ? Color.accentColor : Color.clear))
    }

    private func appRow(name: String, on: Bool, highlighted: Bool) -> some View {
        HStack(spacing: 6) {
            if highlighted {
                Image(nsImage: GuideIcon.image).resizable().frame(width: 14, height: 14)
            } else {
                RoundedRectangle(cornerRadius: 3).fill(.quaternary).frame(width: 14, height: 14)
            }
            Text(name).font(.system(size: 10, weight: highlighted ? .semibold : .regular))
                .foregroundStyle(highlighted ? .primary : .secondary)
            Spacer()
            Capsule().fill(on ? Color.accentColor : Color.gray.opacity(0.35))
                .frame(width: 24, height: 13)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(1.5) }
        }
        .padding(.horizontal, 7).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color.accentColor.opacity(0.15) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(highlighted ? Color.accentColor : .clear, lineWidth: 1.5))
    }
}

enum GuideIcon {
    /// The app icon at a size that stays sharp in the panel.
    static let image: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icns = NSImage(contentsOf: url) {
            return icns
        }
        return NSApp.applicationIconImage
    }()
}
