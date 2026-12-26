// SPDX-License-Identifier: GPL-3.0-or-later
#if DEBUG
import AppKit
import MynahCore
import SwiftUI

/// Debug builds only: `MYNAH_SNAPSHOTS=<folder> .build/debug/Mynah` renders the Welcome window's step 3, Settings →
/// General and the permission guide in fixed states to PNGs, offscreen (no window is ever shown), then quits.
@MainActor
enum Snapshots {
    static func render(to folder: String) {
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        let failedEN = PolishState.failed(L.downloadError(offline, .en))
        let failedRU = PolishState.failed(L.downloadError(offline, .ru))
        let welcome: [(String, AppLanguage, ModelStatus, PolishState)] = [
            ("welcome-1-downloading", .en, .ready, .downloading(0.42)),
            ("welcome-1-downloading", .ru, .ready, .downloading(0.42)),
            ("welcome-2-ready", .en, .ready, .ready),
            ("welcome-2-ready", .ru, .ready, .ready),
            ("welcome-3-error", .en, .ready, failedEN),
            ("welcome-3-error", .ru, .ready, failedRU),
            ("welcome-4-waiting-for-speech-model", .en, .loading(0.63), .waiting),
            ("welcome-5-no-space", .ru, .ready, .noSpace(needed: PolishDownload.requiredFreeBytes, available: 1_800_000_000)),
            ("welcome-6-skipped", .en, .ready, .off),
        ]
        for (name, lang, speech, polish) in welcome {
            let settings = settingsModel(lang)
            settings.polishState = polish
            let model = WelcomeModel()
            (model.microphone, model.accessibility, model.model) = (.granted, true, speech)
            write(WelcomeView(model: model, settings: settings, onOpenSettings: {}, onFinish: {}),
                  size: CGSize(width: 600, height: 780), to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
        }
        for lang in AppLanguage.allCases {
            let settings = settingsModel(lang)
            settings.polishState = lang == .en ? failedEN : failedRU
            write(GeneralPage(model: settings), size: CGSize(width: 560, height: 520),
                  to: dir.appendingPathComponent("settings-general-error-\(lang.rawValue).png"))
        }
        let guides: [(String, GuidePermission, AppLanguage, Bool)] = [
            ("guide-1-accessibility", .accessibility, .en, false),
            ("guide-1-accessibility", .accessibility, .ru, false),
            ("guide-2-microphone", .microphone, .en, false),
            ("guide-2-microphone", .microphone, .ru, false),
            ("guide-3-granted", .accessibility, .en, true),
        ]
        for (name, permission, lang, granted) in guides {
            let content = GuideContent()
            (content.permission, content.language, content.granted) = (permission, lang, granted)
            write(GuideScene(content: content), size: GuideScene.canvas,
                  to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
        }
    }

    private static func settingsModel(_ lang: AppLanguage) -> SettingsModel {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mynah-snap-\(UUID().uuidString).json")
        let model = SettingsModel(store: SettingsStore(fileURL: file))
        model.settings.language = lang
        return model
    }

    /// Opaque white background with a margin, so the picture reads on a dark page too.
    private static func write(_ view: some View, size: CGSize, to url: URL) {
        let margin: CGFloat = 24
        let framed = view.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(margin)
            .background(Color.white)
        let full = CGRect(x: 0, y: 0, width: size.width + 2 * margin, height: size.height + 2 * margin)
        let hosting = NSHostingView(rootView: framed)
        hosting.frame = full
        let window = NSWindow(contentRect: full, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print(url.path)
    }
}

/// The guide panel where it would sit next to a mock System Settings window (placed by `PermissionGuide.panelFrame`).
private struct GuideScene: View {
    static let canvas = CGSize(width: 1000, height: 560)
    static let settingsWindow = CGRect(x: 30, y: 30, width: 580, height: 500)  // AppKit coordinates in the canvas
    @ObservedObject var content: GuideContent

    var body: some View {
        let panel = PermissionGuideView(content: content) {}
        let size = NSHostingView(rootView: panel).fittingSize
        let frame = PermissionGuide.panelFrame(size: size, settingsWindow: Self.settingsWindow,
                                               screen: CGRect(origin: .zero, size: Self.canvas))
        ZStack(alignment: .topLeading) {
            Color(nsColor: .underPageBackgroundColor)
            MockSettingsWindow(pane: PermissionGuide.pane(content.permission), granted: content.granted)
                .frame(width: Self.settingsWindow.width, height: Self.settingsWindow.height)
                .offset(x: Self.settingsWindow.minX, y: Self.canvas.height - Self.settingsWindow.maxY)
            panel.frame(width: size.width, height: size.height)
                .shadow(radius: 12, y: 4)
                .offset(x: frame.minX, y: Self.canvas.height - frame.maxY)
        }
    }
}

private struct MockSettingsWindow: View {
    let pane: String
    let granted: Bool

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) }
                }
                .padding(.bottom, 14)
                ForEach(["Wi‑Fi", "Bluetooth", "Network", "General", "Appearance", "Accessibility", "Privacy & Security",
                         "Desktop & Dock", "Displays"], id: \.self) { item in
                    Text(item).font(.system(size: 12))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(item == "Privacy & Security" ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 5)
                            .fill(item == "Privacy & Security" ? Color.accentColor : Color.clear))
                }
                Spacer()
            }
            .padding(12)
            .frame(width: 180)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            VStack(alignment: .leading, spacing: 12) {
                Text("‹  \(pane)").font(.system(size: 15, weight: .bold))
                Text("Allow the applications below to …").font(.system(size: 11)).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    row("Terminal", on: true)
                    Divider()
                    row("Mynah", on: granted)
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                Spacer()
            }
            .padding(18)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
        .shadow(radius: 10, y: 3)
    }

    private func row(_ name: String, on: Bool) -> some View {
        HStack {
            RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 20, height: 20)
            Text(name).font(.system(size: 12))
            Spacer()
            Toggle("", isOn: .constant(on)).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}
#endif
