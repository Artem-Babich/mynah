// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import AppKit
import Combine
import MynahCore
import SwiftUI

/// Live statuses behind the Welcome checklist. Permissions are re-read every second while the
/// window is open, so a toggle flipped in System Settings shows up on its own.
@MainActor
final class WelcomeModel: ObservableObject {
    @Published var microphone: PermissionStatus = WelcomeModel.currentMicrophone()
    @Published var accessibility: Bool = Paster.isTrusted
    @Published var model: ModelStatus = .loading(0)
    @Published var accessibilityRequested = false
    /// The guide next to System Settings (0.7.3).
    let guide = PermissionGuideController()
    /// Brings the window back to the front. Fired when the microphone prompt is answered and when
    /// Accessibility flips to granted: macOS hands focus back to the previous app after system dialogs.
    var onNeedsFocus: (() -> Void)?

    /// `speechModel`: the setting (also changed in Settings).
    func checklist(_ speechModel: SpeechModel, polish: PolishState) -> OnboardingChecklist {
        OnboardingChecklist(microphone: microphone, accessibility: accessibility, model: model, speechModel: speechModel,
                            polish: polish)
    }

    func refresh() {
        microphone = Self.currentMicrophone()
        let ax = Paster.isTrusted
        if ax, !accessibility { onNeedsFocus?() }
        accessibility = ax
    }

    func requestMicrophone() {
        switch microphone {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Log.info("microphone granted=\(granted)")
                Task { @MainActor in
                    self.refresh()
                    self.onNeedsFocus?()
                }
            }
        case .denied:
            openSystemSettings(for: .microphone)
        case .granted:
            break
        }
    }

    func requestAccessibility() {
        accessibilityRequested = true
        Paster.requestAccessibility()  // adds Mynah to the list and offers "Open System Settings"
        guide.requested(.accessibility)
    }

    /// Opens the pane and shows the guide next to it.
    func openSystemSettings(for permission: GuidePermission) {
        Self.openPrivacyPane(permission == .accessibility ? "Privacy_Accessibility" : "Privacy_Microphone")
        guide.openedSettings(for: permission)
    }

    static func currentMicrophone() -> PermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    let model = WelcomeModel()
    private var window: NSWindow?
    private var timer: Timer?
    private let settings: SettingsModel
    private let openSettings: () -> Void

    init(settings: SettingsModel, openSettings: @escaping () -> Void) {
        self.settings = settings
        self.openSettings = openSettings
        super.init()
        model.onNeedsFocus = { [weak self] in self?.bringToFront() }
        model.guide.onGranted = { [weak self] in
            if self?.window?.isVisible == true { self?.bringToFront() }
        }
    }

    /// On screen: an automatic update waits until it is closed (0.8.4).
    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 600, height: 780),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.title = ""
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentViewController = NSHostingController(rootView: WelcomeView(
                model: model, settings: settings,
                onOpenSettings: { [weak self] in self?.openSettings() },
                onFinish: { [weak self] in self?.window?.performClose(nil) }))
            w.center()
            window = w
        }
        model.refresh()
        startPolling()
        bringToFront()
    }

    private func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.model.refresh() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        settings.settings.onboardingCompleted = true
    }
}

// MARK: view

struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var settings: SettingsModel
    let onOpenSettings: () -> Void
    let onFinish: () -> Void
    @State private var tryText = ""

    /// The largest icon representation, downscaled — NSApp.applicationIconImage hands SwiftUI a tiny rep that looks pixelated.
    private static let appIcon: NSImage = {
        var bundled = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        #if DEBUG
        // A debug binary from `swift build` has no bundle: take the repo's icon, so snapshots show the real one.
        if bundled == nil, FileManager.default.fileExists(atPath: "resources/AppIcon.icns") {
            bundled = URL(fileURLWithPath: "resources/AppIcon.icns")
        }
        #endif
        if let url = bundled,
           let icns = NSImage(contentsOf: url),
           let best = icns.representations.max(by: { $0.pixelsWide < $1.pixelsWide }),
           let cg = best.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            Log.info("welcome icon: \(url.lastPathComponent) best rep \(cg.width)px")
            return NSImage(cgImage: cg, size: NSSize(width: 192, height: 192))
        }
        Log.info("welcome icon: AppIcon.icns not found in \(Bundle.main.bundlePath) — using applicationIconImage")
        return NSApp.applicationIconImage
    }()

    private var lang: AppLanguage { settings.settings.language }
    private var toggle: String { settings.settings.toggleHotkey?.label ?? "—" }

    var body: some View {
        let list = model.checklist(settings.settings.speechModel, polish: settings.polishState)
        VStack(spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Image(nsImage: Self.appIcon).resizable().interpolation(.high).frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.t(.welcomeTitle, lang)).font(.system(size: 24, weight: .bold))
                        Text(L.t(.welcomeSubtitle, lang)).foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 0) {
                    StepRow(number: 1, title: L.t(.stepMicTitle, lang),
                            hint: model.microphone == .denied ? L.t(.stepMicDenied, lang) : L.t(.stepMicHint, lang),
                            state: list.microphoneStep, lang: lang) {
                        Button(model.microphone == .denied ? L.t(.openSystemSettings, lang) : L.t(.stepMicButton, lang)) {
                            model.requestMicrophone()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Divider()
                    StepRow(number: 2, title: L.t(.stepAxTitle, lang),
                            hint: list.accessibilityStep == .locked ? L.t(.stepLockedHint, lang)
                                : model.accessibilityRequested ? L.t(.stepAxWaiting, lang) : L.t(.stepAxHint, lang),
                            state: list.accessibilityStep, lang: lang) {
                        HStack {
                            if model.accessibilityRequested {
                                Button(L.t(.openSystemSettings, lang)) {
                                    model.openSystemSettings(for: .accessibility)
                                }
                            }
                            Button(L.t(.stepAxButton, lang)) { model.requestAccessibility() }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    Divider()
                    StepRow(number: 3, title: L.t(.stepModelTitle, lang), hint: list.modelHint(lang),
                            state: list.modelStep, lang: lang, hintIsError: list.modelStep.isFailed) {
                        if list.modelCanRetry {
                            Button(L.t(.polishRetry, lang)) { settings.retrySpeechModel() }
                        }
                    }
                    Picker(L.t(.speechModel, lang), selection: modelChoice(list)) {
                        ForEach(OnboardingChecklist.modelChoices, id: \.self) { choice in
                            Text(choice.choiceLabel(lang)).tag(choice)
                        }
                    }
                    // No label: the item's title above already says «Speech model» (VoiceOver still reads it).
                    .labelsHidden()
                    .padding(.leading, 42)  // under the item's text: badge 28 + spacing 14
                    .padding(.bottom, 14)
                    // 0.7.4: the polish model is an item of its own, downloaded after the speech model; never blocks
                    // dictation. No item on Intel Macs.
                    if let step = list.polishStep {
                        Divider()
                        StepRow(number: 4, title: OnboardingChecklist.polishTitle(lang), hint: list.polishHint(lang),
                                state: step, lang: lang, hintIsError: list.polish.canRetry,
                                progress: polishProgress(list.polish)) {
                            Button(L.t(.polishRetry, lang)) { settings.retryPolish() }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.5)))

                VStack(alignment: .leading, spacing: 10) {
                    Text(L.t(.howToTitle, lang)).font(.headline)
                    HowToRow(keys: toggle, text: L.t(.howToTap, lang))
                    HowToRow(keys: toggle, text: L.t(.howToHold, lang))
                    HowToRow(keys: settings.settings.cancelHotkey?.label ?? "—", text: L.t(.howToCancel, lang))
                    Text(L.t(.howToMore, lang)).font(.caption).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(L.t(.tryTitle, lang)).font(.headline)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $tryText)
                            .font(.system(size: 14))
                            .frame(height: 90)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                            .disabled(!list.canTry)
                        if tryText.isEmpty {
                            Text(list.canTry ? L.f(.tryPlaceholder, lang, toggle) : L.t(.tryLocked, lang))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 12).padding(.vertical, 14)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .padding(28)
        }
        // Always visible, below the scrolling content.
        Divider()
        HStack {
            Button(L.t(.welcomeOpenSettings, lang), action: onOpenSettings)
            Spacer()
            // Finish only once both permissions are granted (the window's close button still works).
            Button(L.t(.welcomeFinish, lang), action: onFinish)
                .keyboardShortcut(.defaultAction)
                .disabled(list.microphoneStep != .done || list.accessibilityStep != .done)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        }
        .frame(width: 600, height: 780)
    }

    /// The polish item's trailing side: a bar while downloading, a spinner while loading, nothing while waiting.
    private func polishProgress(_ state: PolishState) -> StepProgress {
        switch state {
        case .downloading: return .bar
        case .loading: return .spinner
        default: return .none
        }
    }

    /// Writes the same `speechModel` setting as Settings; the app then loads that model (R53).
    private func modelChoice(_ list: OnboardingChecklist) -> Binding<SpeechModel> {
        Binding(
            get: { list.speechModel },
            set: { choice in
                var next = list
                next.choose(choice)
                model.model = next.model
                settings.settings.speechModel = choice
            })
    }
}

enum StepProgress { case bar, spinner, none }

private extension StepState {
    var isFailed: Bool { if case .failed = self { return true } else { return false } }
}

/// One checklist item: a status badge (number, ✅ or ⚠️), title and hint, and Done / progress / its button on the
/// right. A failed item shows its button too («Retry» for the speech and polish models).
private struct StepRow<Action: View>: View {
    let number: Int
    let title: String
    let hint: String
    let state: StepState
    let lang: AppLanguage
    var hintIsError = false
    var progress: StepProgress = .bar
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            badge
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(hint).font(.caption)
                    .foregroundStyle(hintIsError ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 14)
        .opacity(state == .locked ? 0.5 : 1)
    }

    /// Fixed width, so the title does not move when the number turns into ✅ or ⚠️.
    private var badge: some View {
        badgeIcon.frame(width: 28)
    }

    @ViewBuilder private var badgeIcon: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 24)).foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundStyle(.orange)
        default:
            Text("\(number)").font(.system(size: 13, weight: .bold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(state == .locked ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.accentColor)))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .done:
            Text(L.t(.stepDone, lang)).foregroundStyle(.green)
        case .active, .failed:
            action()
        case .inProgress(let p):
            switch progress {
            case .bar:
                HStack(spacing: 8) {
                    ProgressView(value: p).frame(width: 110).accessibilityLabel(title)
                    Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            case .spinner:
                ProgressView().controlSize(.small)
            case .none:
                EmptyView()
            }
        case .locked:
            EmptyView()
        }
    }
}

private struct HowToRow: View {
    let keys: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            KeyCaps(label: keys).frame(minWidth: 70, alignment: .leading)
            Text(text)
        }
    }
}
