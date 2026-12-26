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

    /// `speechModel`: the setting (also changed from the menu and Settings).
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
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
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
                            state: list.modelStep, lang: lang) { EmptyView() }
                    Picker(L.t(.speechModel, lang), selection: modelChoice(list)) {
                        ForEach(OnboardingChecklist.modelChoices, id: \.self) { choice in
                            Text(choice.choiceLabel(lang)).tag(choice)
                        }
                    }
                    .padding(.leading, 38)
                    .padding(.bottom, 14)
                    // Step 3's second download (0.7.3): right after the speech model; never blocks dictation.
                    if let step = list.polishStep {
                        Divider().padding(.leading, 38)
                        PolishModelRow(list: list, step: step, lang: lang,
                                       onSkip: { settings.settings.textPolish = false },
                                       onTurnOn: { settings.settings.textPolish = true },
                                       onRetry: { settings.retryPolish() })
                            .padding(.leading, 38)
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

                HStack {
                    Button(L.t(.welcomeOpenSettings, lang), action: onOpenSettings)
                    Spacer()
                    // Finish only once both permissions are granted (the window's close button still works).
                    Button(L.t(.welcomeFinish, lang), action: onFinish)
                        .keyboardShortcut(.defaultAction)
                        .disabled(list.microphoneStep != .done || list.accessibilityStep != .done)
                }
            }
            .padding(28)
        }
        .frame(width: 600, height: 780)
    }

    /// Writes the same `speechModel` setting as the menu and Settings; the app then loads that model (R53).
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

private struct StepRow<Action: View>: View {
    let number: Int
    let title: String
    let hint: String
    let state: StepState
    let lang: AppLanguage
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            badge
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 14)
        .opacity(state == .locked ? 0.5 : 1)
    }

    @ViewBuilder private var badge: some View {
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
        case .active:
            action()
        case .inProgress(let p):
            HStack(spacing: 8) {
                ProgressView(value: p).frame(width: 110)
                Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        case .locked, .failed:
            EmptyView()
        }
    }
}

/// «Text polish model (2.5 GB)»: progress, ✅, error with «Retry», or «off» with «Turn on»; «Skip» while it is
/// not ready turns polish off and cancels the download in one click.
private struct PolishModelRow: View {
    let list: OnboardingChecklist
    let step: StepState
    let lang: AppLanguage
    let onSkip: () -> Void
    let onTurnOn: () -> Void
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 3) {
                Text(OnboardingChecklist.polishTitle(lang)).font(.system(size: 13, weight: .semibold))
                Text(list.polishHint(lang)).font(.caption)
                    .foregroundStyle(list.polish.canRetry ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                if list.polishCanSkip {
                    Button(L.t(.polishSkip, lang), action: onSkip).buttonStyle(.link).font(.caption)
                        .accessibilityLabel("\(L.t(.polishSkip, lang)): \(OnboardingChecklist.polishTitle(lang))")
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private var badge: some View {
        switch step {
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(.orange)
        default:
            Image(systemName: "sparkles").font(.system(size: 16)).foregroundStyle(Color.accentColor)
                .frame(width: 20).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch (step, list.polish) {
        case (.done, _):
            Text(L.t(.stepDone, lang)).foregroundStyle(.green)
        case (_, .waiting):
            EmptyView()
        case (_, .loading):
            ProgressView().controlSize(.small)
        case (.inProgress(let p), _):
            HStack(spacing: 8) {
                ProgressView(value: p).frame(width: 110).accessibilityLabel(L.t(.polishProgressLabel, lang))
                Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        case (.failed, _):
            Button(L.t(.polishRetry, lang), action: onRetry)
        case (.active, _):
            Button(L.t(.polishTurnOn, lang), action: onTurnOn)
        case (.locked, _):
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
