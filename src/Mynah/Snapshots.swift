// SPDX-License-Identifier: GPL-3.0-or-later
#if DEBUG
import AppKit
import MynahCore
import SwiftUI

/// Debug builds only: `MYNAH_SNAPSHOTS=<folder> .build/debug/Mynah` renders every screen the user sees — the Welcome
/// window, each Settings page, the menu-bar menu, the live bar and the permission guide — in fixed states to PNGs,
/// offscreen (no window is ever shown), then quits.
@MainActor
enum Snapshots {
    static func render(to folder: String) {
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        let failed = { (lang: AppLanguage) in PolishState.failed(L.downloadError(offline, lang)) }
        let noSpace = PolishState.noSpace(needed: PolishDownload.requiredFreeBytes, available: 1_800_000_000)

        // Welcome: the permission steps, then the downloads.
        typealias WelcomeCase = (String, PermissionStatus, Bool, Bool, ModelStatus, (AppLanguage) -> PolishState)
        let welcome: [WelcomeCase] = [
            ("welcome-0-fresh", .notDetermined, false, false, .loading(0.18), { _ in .waiting }),
            ("welcome-0b-mic-denied", .denied, false, false, .loading(0.55), { _ in .waiting }),
            ("welcome-0c-accessibility-waiting", .granted, false, true, .ready, { _ in .downloading(0.07) }),
            ("welcome-1-downloading", .granted, true, false, .ready, { _ in .downloading(0.42) }),
            ("welcome-2-ready", .granted, true, false, .ready, { _ in .ready }),
            ("welcome-3-error", .granted, true, false, .ready, failed),
            ("welcome-4-waiting-for-speech-model", .granted, true, false, .loading(0.63), { _ in .waiting }),
            ("welcome-5-no-space", .granted, true, false, .ready, { _ in noSpace }),
            ("welcome-7-intel", .granted, true, false, .ready, { _ in .unsupported }),
            ("welcome-8-speech-model-failed", .granted, true, false, .failed(L.downloadError(offline, .en)),
             { _ in .waiting }),
        ]
        for (name, mic, ax, axRequested, speech, polish) in welcome {
            for lang in AppLanguage.allCases {
                let settings = settingsModel(lang)
                settings.polishState = polish(lang)
                let model = WelcomeModel()
                (model.microphone, model.accessibility, model.model, model.accessibilityRequested) = (mic, ax, speech, axRequested)
                write(WelcomeView(model: model, settings: settings, onOpenSettings: {}, onFinish: {}),
                      size: CGSize(width: 600, height: 780), to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }

        // Settings: every page; General in each polish state.
        let history = historyModel()
        let emptyHistory = historyModel(empty: true)
        typealias SettingsCase = (String, SettingsPage, Bool, (AppLanguage) -> PolishState)
        let pages: [SettingsCase] = [
            ("settings-1-home", .home, false, { _ in .ready }),
            ("settings-1b-home-empty", .home, true, { _ in .ready }),
            ("settings-2-vocabulary", .vocabulary, false, { _ in .ready }),
            ("settings-2b-vocabulary-empty", .vocabulary, true, { _ in .ready }),
            ("settings-3-shortcuts", .shortcuts, false, { _ in .ready }),
            ("settings-4-sound", .sound, false, { _ in .ready }),
            ("settings-5-general-ready", .general, false, { _ in .ready }),
            ("settings-5b-general-downloading", .general, false, { _ in .downloading(0.42) }),
            ("settings-5c-general-error", .general, false, failed),
            ("settings-5d-general-no-space", .general, false, { _ in noSpace }),
            ("settings-5f-general-intel", .general, false, { _ in .unsupported }),
        ]
        for (name, page, empty, polish) in pages {
            for lang in AppLanguage.allCases {
                let settings = settingsModel(lang)
                settings.polishState = polish(lang)
                if !empty {
                    settings.settings.replacements = [Replacement(from: "my nah", to: "Mynah"),
                                                      Replacement(from: "um", to: "")]
                }
                write(SettingsPageView(page: page, settings: settings, history: empty ? emptyHistory : history)
                        .environment(\.locale, lang.locale),
                      size: CGSize(width: 620, height: page == .general ? 1040 : 560),
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }
        // General in the narrowest Settings window (720 pt minus the sidebar): the file buttons wrap, never truncate.
        for lang in AppLanguage.allCases {
            let settings = settingsModel(lang)
            settings.polishState = .ready
            write(SettingsPageView(page: .general, settings: settings, history: history)
                    .environment(\.locale, lang.locale),
                  size: CGSize(width: 520, height: 1040),
                  to: dir.appendingPathComponent("settings-5g-general-narrow-\(lang.rawValue).png"))
        }

        // General with the speech model loading or failed (0.7.8: it is chosen only here), and with the longest model
        // name chosen; at the usual and the narrowest width. The model's name is never truncated next to its label.
        let speechCases: [(String, CGFloat, (AppLanguage) -> ModelStatus, SpeechModel)] = [
            ("settings-5h-general-speech-loading", 620, { _ in .loading(0.42) }, .parakeetV3),
            ("settings-5i-general-speech-error", 620, { .failed(L.downloadError(offline, $0)) }, .parakeetV3),
            ("settings-5j-general-narrow-speech-loading", 520, { _ in .loading(0.42) }, .parakeetV3),
            ("settings-5k-general-narrow-speech-error", 520, { .failed(L.downloadError(offline, $0)) }, .parakeetV3),
            ("settings-5l-general-long-model", 620, { _ in .ready }, .tinyasrBgSrHrBsSlMk),
            ("settings-5m-general-narrow-long-model", 520, { _ in .ready }, .tinyasrBgSrHrBsSlMk),
        ]
        for (name, width, speech, chosen) in speechCases {
            for lang in AppLanguage.allCases {
                let settings = settingsModel(lang)
                settings.polishState = .ready
                settings.speechModelStatus = speech(lang)
                settings.settings.speechModel = chosen
                write(SettingsPageView(page: .general, settings: settings, history: history)
                        .environment(\.locale, lang.locale),
                      size: CGSize(width: width, height: 1100),
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }

        // R54 (0.8.4): «Install updates automatically» off (the default) and on, at the usual and the narrowest width.
        let autoUpdateCases: [(String, CGFloat, Bool)] = [
            ("settings-5r-general-auto-update-off", 620, false),
            ("settings-5s-general-auto-update-on", 620, true),
            ("settings-5t-general-narrow-auto-update-off", 520, false),
            ("settings-5u-general-narrow-auto-update-on", 520, true),
        ]
        for (name, width, on) in autoUpdateCases {
            for lang in AppLanguage.allCases {
                let settings = settingsModel(lang)
                settings.polishState = .ready
                settings.speechModelStatus = .ready
                settings.settings.installUpdatesAutomatically = on
                write(SettingsPageView(page: .general, settings: settings, history: history)
                        .environment(\.locale, lang.locale),
                      size: CGSize(width: width, height: 1100),
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }

        // R61 (0.8.2): «Recognition languages» with tinyasr en-ru-uk: primary Russian and second English (the owner's
        // settings after the migration), and with no second language; at the usual and the narrowest width.
        let languageCases: [(String, CGFloat, String?)] = [
            ("settings-5n-general-languages", 620, "en"),
            ("settings-5o-general-narrow-languages", 520, "en"),
            ("settings-5p-general-languages-no-second", 620, nil),
            ("settings-5q-general-narrow-languages-no-second", 520, nil),
        ]
        for (name, width, second) in languageCases {
            for lang in AppLanguage.allCases {
                let settings = settingsModel(lang)
                settings.polishState = .ready
                settings.speechModelStatus = .ready
                settings.settings.speechModel = .tinyasrEnRuUk
                settings.settings.setPrimaryLanguage("ru", for: .tinyasrEnRuUk)
                settings.settings.setSecondaryLanguage(second, for: .tinyasrEnRuUk)
                write(SettingsPageView(page: .general, settings: settings, history: history)
                        .environment(\.locale, lang.locale),
                      size: CGSize(width: width, height: 1100),
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }

        // The whole Settings window with its sidebar (0.7.9: Home, General, Shortcuts, Sound, Vocabulary), at its default
        // size (820×600) and its minimum (720×480), on General with the longest model name chosen.
        for (name, size) in [("settings-0-window", CGSize(width: 820, height: 600)),
                             ("settings-0b-window-narrow", CGSize(width: 720, height: 480))] {
            for lang in AppLanguage.allCases {
                let settings = settingsModel(lang)
                settings.polishState = .ready
                settings.settings.speechModel = .tinyasrBgSrHrBsSlMk
                settings.page = .general
                write(SettingsView(settings: settings, history: history), size: size,
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }

        // Welcome with the longest model name chosen: the list shows it whole.
        for lang in AppLanguage.allCases {
            let settings = settingsModel(lang)
            settings.polishState = .ready
            settings.settings.speechModel = .tinyasrBgSrHrBsSlMk
            let model = WelcomeModel()
            (model.microphone, model.accessibility, model.model) = (.granted, true, .ready)
            write(WelcomeView(model: model, settings: settings, onOpenSettings: {}, onFinish: {}),
                  size: CGSize(width: 600, height: 780), to: dir.appendingPathComponent("welcome-9-long-model-\(lang.rawValue).png"))
        }

        // The menu-bar menu: the same items the app shows (StatusMenu), drawn like an NSMenu.
        // Each in a light and a dark menu (0.8.7).
        let menus: [(String, Bool, Bool, Bool, String?, String?)] = [
            ("menu-1-ready", true, true, false, nil, nil),
            ("menu-4-no-accessibility-no-history", false, false, false, nil, nil),
            ("menu-5-polish-failed", true, true, true, nil, nil),
            ("menu-6-update-available", true, true, false, "0.8.7", nil),  // a scheduled check found 0.8.7 (0.8.0)
            ("menu-7-update-and-polish-failed", true, true, true, "0.8.7", nil),
            ("menu-8-update-installs-soon", true, true, false, nil, "0.8.7"),  // installs itself when idle (0.8.7)
        ]
        for (name, withHistory, trusted, polishFailed, update, installing) in menus {
            for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                for lang in AppLanguage.allCases {
                    let keys = L.f(.tapOrHold, lang, HotkeyConfig.dictate.label)
                    let input = StatusMenu.Input(
                        status: L.f(.ready, lang, keys), recent: withHistory ? history.entries.map(\.text) : [],
                        accessibilityTrusted: trusted, polishFailed: polishFailed, update: update,
                        installingUpdate: installing)
                    write(MenuMock(items: StatusMenu.items(input, lang), lang: lang, update: update ?? installing),
                          size: MenuMock.size, background: .clear, appearance: appearance,
                          to: dir.appendingPathComponent("\(name)-\(theme)-\(lang.rawValue).png"))
                }
            }
        }

        // The menu-bar icon without and with the update dot (0.8.0), on a light and a dark menu bar, enlarged.
        for (theme, appearance, bar) in [("light", NSAppearance.Name.aqua, NSColor(white: 0.94, alpha: 1)),
                                         ("dark", NSAppearance.Name.darkAqua, NSColor(white: 0.17, alpha: 1))] {
            for (suffix, dot) in [("no-dot", false), ("dot", true)] {
                writeIcon(dot: dot, appearance: appearance, bar: bar,
                          to: dir.appendingPathComponent("icon-\(theme)-\(suffix).png"))
            }
        }

        // The live bar.
        typealias BarCase = (String, OverlayState.Phase, String, Bool, Bool)
        let bars: [BarCase] = [
            ("bar-1-listening", .recording, "", false, false),
            ("bar-2-live-text", .recording, "Let's meet on Tuesday at ten and go over the release plan", true, true),
            ("bar-3-transcribing", .transcribing, "", true, false),
        ]
        for (name, phase, text, recognizing, polishing) in bars {
            for lang in AppLanguage.allCases {
                L.current = lang
                let state = OverlayState()
                (state.phase, state.text, state.recognizing, state.polishing, state.level) = (phase, text, recognizing, polishing, 0.6)
                state.startedAt = Date().addingTimeInterval(-7)
                write(OverlayView(state: state) { _ in }.background(Color(nsColor: .windowBackgroundColor).opacity(0.92)),
                      size: CGSize(width: OverlayLayout.width, height: OverlayLayout.minHeight),
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }
        L.current = .en

        let guides: [(String, GuidePermission, Bool)] = [
            ("guide-1-accessibility", .accessibility, false),
            ("guide-2-microphone", .microphone, false),
            ("guide-3-granted", .accessibility, true),
        ]
        for (name, permission, granted) in guides {
            for lang in AppLanguage.allCases {
                let content = GuideContent()
                (content.permission, content.language, content.granted) = (permission, lang, granted)
                write(GuideScene(content: content), size: GuideScene.canvas,
                      to: dir.appendingPathComponent("\(name)-\(lang.rawValue).png"))
            }
        }
    }

    private static func historyModel(empty: Bool = false) -> HistoryModel {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mynah-snap-\(UUID().uuidString).json")
        let model = HistoryModel(store: HistoryStore(fileURL: file))
        if empty { return model }
        let now = Date()
        model.add(HistoryEntry(date: now.addingTimeInterval(-86_400), text: "Can you send me the latest numbers before the call?",
                               audioDuration: 4, appBundleID: "com.apple.mail", appName: "Mail"))
        model.add(HistoryEntry(date: now.addingTimeInterval(-3_600), text: "Давай созвонимся завтра в десять и обсудим план релиза.",
                               audioDuration: 5, appBundleID: "com.apple.Notes", appName: "Notes"))
        model.add(HistoryEntry(date: now.addingTimeInterval(-120), text: "Let's meet on Tuesday at ten and go over the release plan, then ship it on Friday.",
                               audioDuration: 6, appBundleID: "com.apple.TextEdit", appName: "TextEdit"))
        return model
    }

    private static func settingsModel(_ lang: AppLanguage) -> SettingsModel {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mynah-snap-\(UUID().uuidString).json")
        let model = SettingsModel(store: SettingsStore(fileURL: file))
        model.settings.language = lang
        model.speechModelStatus = .ready
        return model
    }

    /// Opaque white background with a margin, so the picture reads on a dark page too.
    private static func write(_ view: some View, size: CGSize, background: Color = Color(nsColor: .windowBackgroundColor),
                              appearance: NSAppearance.Name = .aqua, to url: URL) {
        let margin: CGFloat = 24
        let framed = view.frame(width: size.width, height: size.height)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(margin)
            .background(Color.white)
        let full = CGRect(x: 0, y: 0, width: size.width + 2 * margin, height: size.height + 2 * margin)
        let hosting = NSHostingView(rootView: framed)
        hosting.frame = full
        let window = NSWindow(contentRect: full, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        flattenVibrancy(hosting)
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print(url.path)
    }

    /// The real status-item drawing (StatusIcon on a borderless button) on a strip of menu bar, with the usual white
    /// margin, drawn at 8× (scaled bounds, so the symbol stays vector-sharp) so the dot can be judged.
    private static func writeIcon(dot: Bool, appearance: NSAppearance.Name, bar: NSColor, to url: URL) {
        let strip = CGSize(width: 44, height: 24), scale: CGFloat = 8, margin: CGFloat = 4
        let size = CGSize(width: strip.width + 2 * margin, height: strip.height + 2 * margin)
        let root = Fill(frame: CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale), color: .white)
        root.bounds = CGRect(origin: .zero, size: size)
        let menuBar = Fill(frame: CGRect(x: margin, y: margin, width: strip.width, height: strip.height), color: bar)
        root.addSubview(menuBar)
        let button = NSButton(frame: CGRect(x: (strip.width - 24) / 2, y: 1, width: 24, height: 22))
        button.isBordered = false
        button.imagePosition = .imageOnly
        StatusIcon.apply(to: button, symbol: "mic", tint: nil, dot: dot, accessibilityLabel: "Mynah")
        button.contentTintColor = .labelColor  // the menu bar draws the template symbol in full black / white
        menuBar.addSubview(button)
        let window = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = root
        root.bounds = CGRect(origin: .zero, size: size)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return }
        root.cacheDisplay(in: root.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print(url.path)
    }

    private final class Fill: NSView {
        let color: NSColor
        init(frame: CGRect, color: NSColor) { self.color = color; super.init(frame: frame) }
        required init?(coder: NSCoder) { nil }
        override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
    }

    /// Offscreen, the vibrant material of the sidebar's selected row caches as a black block. Drawn instead as the
    /// plain grey a selected row has when the window is not in front.
    private static func flattenVibrancy(_ view: NSView) {
        if let row = view as? NSTableRowView {
            row.isEmphasized = false
            for effect in row.subviews.compactMap({ $0 as? NSVisualEffectView }) where !effect.isHidden {
                effect.isHidden = true
                let plain = NSView(frame: effect.frame)
                plain.wantsLayer = true
                (row.window?.appearance ?? NSAppearance(named: .aqua)!).performAsCurrentDrawingAppearance {
                    plain.layer?.backgroundColor = NSColor.unemphasizedSelectedContentBackgroundColor.cgColor
                }
                plain.layer?.cornerRadius = 5
                row.addSubview(plain, positioned: .below, relativeTo: effect)
            }
        }
        view.subviews.forEach(flattenVibrancy)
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
/// The menu-bar menu drawn like an NSMenu (an NSMenu cannot be rendered offscreen): the StatusMenu items the app shows,
/// menu font, greyed-out info lines, ✓ for a checked item, › for a submenu, ⌘ shortcuts on the right, the update item
/// bold in the accent colour; light or dark from the window's appearance.
private struct MenuMock: View {
    @Environment(\.colorScheme) private var scheme
    static let size = CGSize(width: 380, height: 420)
    let items: [StatusMenu.Item]
    let lang: AppLanguage
    var update: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items.indices, id: \.self) { i in row(items[i]) }
        }
        .padding(.vertical, 5)
        .frame(width: 330)  // NSMenu grows to its widest item; 330 fits the longest update item (0.8.7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: scheme == .dark ? 0.17 : 0.96)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .padding(.top, 6)
    }

    @ViewBuilder private func row(_ item: StatusMenu.Item) -> some View {
        switch item {
        case .separator:
            Divider().padding(.horizontal, 10).padding(.vertical, 5)
        case .info(let text):
            line(text, enabled: false)
        case .recent(let title, _):
            line(title)
        case .action(let action):
            line(action.title(lang, version: update), highlighted: action.isHighlighted,
                 trailing: action.keyEquivalent.isEmpty ? nil : "⌘" + action.keyEquivalent)
        }
    }

    private func line(_ text: String, checked: Bool = false, enabled: Bool = true, highlighted: Bool = false,
                      trailing: String? = nil) -> some View {
        HStack(spacing: 0) {
            Text(checked ? "✓" : "").frame(width: 20)
            Text(text).lineLimit(1)
            Spacer(minLength: 12)
            if let trailing { Text(trailing).foregroundStyle(.secondary) }
        }
        .font(.system(size: 13, weight: highlighted ? .bold : .regular))
        .foregroundStyle(highlighted ? Color(nsColor: .controlAccentColor)
                         : enabled ? Color.primary : Color.secondary.opacity(0.7))
        .padding(.leading, 4).padding(.trailing, 14)
        .frame(height: 22)
    }
}
#endif
