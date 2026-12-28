// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Combine
import SwiftUI
import MynahCore

/// The settings window (menu bar → Settings…, ⌘,).
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: SettingsModel
    private let history: HistoryModel
    private var languageObserver: AnyCancellable?

    init(settings: SettingsModel, history: HistoryModel) {
        self.settings = settings
        self.history = history
    }

    /// On screen: an automatic update waits until it is closed (0.8.4).
    var isVisible: Bool { window?.isVisible == true }

    /// `page`: open on that page (the menu's «⚠️ Polish isn't working» opens General); nil keeps the current one.
    func show(page: SettingsPage? = nil) {
        if let page { settings.page = page }
        if window == nil {
            let w = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 820, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            w.title = L.t(.settingsTitle, settings.settings.language)
            w.isReleasedWhenClosed = false
            w.minSize = CGSize(width: 720, height: 480)
            w.contentViewController = NSHostingController(
                rootView: SettingsView(settings: settings, history: history))
            w.center()
            window = w
            languageObserver = settings.$settings.map(\.language).removeDuplicates().sink { [weak w] language in
                w?.title = L.t(.settingsTitle, language)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// The whole window: sidebar + page (internal for the debug snapshots).
struct SettingsView: View {
    @ObservedObject var settings: SettingsModel
    @ObservedObject var history: HistoryModel

    var body: some View {
        let lang = settings.settings.language
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $settings.page) { page in
                Label(page.title(lang), systemImage: page.icon).tag(page)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
        } detail: {
            SettingsPageView(page: settings.page ?? .home, settings: settings, history: history)
        }
        .environment(\.locale, lang.locale)
    }
}

/// One Settings page (the detail column).
struct SettingsPageView: View {
    let page: SettingsPage
    @ObservedObject var settings: SettingsModel
    @ObservedObject var history: HistoryModel

    var body: some View {
        switch page {
        case .home: HomePage(history: history, lang: settings.settings.language, toggleLabel: settings.settings.toggleHotkey?.label)
        case .vocabulary: VocabularyPage(model: settings)
        case .shortcuts: ShortcutsPage(model: settings)
        case .sound: SoundPage(model: settings)
        case .general: GeneralPage(model: settings)
        }
    }
}

// MARK: Home

private struct HomePage: View {
    @ObservedObject var history: HistoryModel
    let lang: AppLanguage
    let toggleLabel: String?
    @State private var copiedID: UUID?

    var body: some View {
        let stats = UsageStats.compute(history.entries)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    StatTile(value: "\(stats.averageWPM)", caption: L.t(.statWPM, lang))
                    StatTile(value: stats.words.formatted(.number.locale(lang.locale)), caption: L.t(.statWords, lang))
                    StatTile(value: "\(stats.appsUsed)", caption: L.t(.statApps, lang))
                    StatTile(value: DurationFormat.short(stats.timeSaved, language: lang), caption: L.t(.statSaved, lang))
                }

                Text(L.t(.recentRecordings, lang)).font(.headline)
                if history.entries.isEmpty {
                    Text(L.f(.emptyHistory, lang, toggleLabel ?? HotkeyConfig.dictate.label))
                        .foregroundStyle(.secondary)
                }
                LazyVStack(spacing: 10) {
                    ForEach(history.entries) { entry in
                        HistoryCard(entry: entry, lang: lang, copied: copiedID == entry.id)
                            .onTapGesture {
                                Paster.copy(entry.text)
                                copiedID = entry.id
                            }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle(L.t(.pageHome, lang))
    }
}

private struct StatTile: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded))
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.6)))
    }
}

private struct HistoryCard: View {
    let entry: HistoryEntry
    let lang: AppLanguage
    let copied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.text).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if let icon = appIcon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                }
                Text([entry.appName, relativeDate].compactMap { $0 }.joined(separator: " · "))
                Spacer()
                Text(copied ? L.t(.copied, lang) : L.t(.clickToCopy, lang))
                    .foregroundStyle(copied ? .green : .secondary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.6)))
        .contentShape(Rectangle())
    }

    private var relativeDate: String {
        let f = RelativeDateTimeFormatter()
        f.locale = lang.locale
        f.unitsStyle = .short
        return f.localizedString(for: entry.date, relativeTo: Date())
    }

    private var appIcon: NSImage? {
        guard let id = entry.appBundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

// MARK: Vocabulary

private struct VocabularyPage: View {
    @ObservedObject var model: SettingsModel
    @State private var from = ""
    @State private var to = ""

    var body: some View {
        let lang = model.settings.language
        Form {
            Section {
                HStack {
                    TextField(L.t(.vocabFrom, lang), text: $from)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField(L.t(.vocabTo, lang), text: $to)
                        .onSubmit(add)
                    Button(L.t(.vocabAdd, lang), action: add)
                        .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text(L.t(.vocabFooter, lang))
            }

            Section(L.t(.vocabHeader, lang)) {
                if model.settings.replacements.isEmpty {
                    Text(L.t(.vocabEmpty, lang)).foregroundStyle(.secondary)
                }
                ForEach(model.settings.replacements) { rule in
                    HStack {
                        Text(rule.from)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(rule.to.isEmpty ? L.t(.vocabDeleteMarker, lang) : rule.to)
                        Spacer()
                        Button(role: .destructive) {
                            model.settings.replacements.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L.t(.pageVocabulary, lang))
    }

    private func add() {
        let f = from.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return }
        model.settings.replacements.append(Replacement(from: f, to: to.trimmingCharacters(in: .whitespaces)))
        from = ""
        to = ""
    }
}

// MARK: Shortcuts

private struct ShortcutsPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let lang = model.settings.language
        Form {
            Section(L.t(.shortcutsHeader, lang)) {
                ForEach(HotkeyRole.allCases, id: \.self) { role in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(role.title(lang))
                            Text(role.hint(lang)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShortcutField(role: role, model: model)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L.t(.pageShortcuts, lang))
    }
}

// MARK: Sound

private struct SoundPage: View {
    @ObservedObject var model: SettingsModel
    @State private var devices: [AudioDevices.Input] = []

    var body: some View {
        let lang = model.settings.language
        Form {
            Section(L.t(.soundEffects, lang)) {
                Picker(L.t(.soundSet, lang), selection: $model.settings.soundTheme) {
                    Text(L.t(.themeSystem, lang)).tag(SoundTheme.system)
                    Text(L.t(.themeSoft, lang)).tag(SoundTheme.soft)
                    Text(L.t(.themeOff, lang)).tag(SoundTheme.off)
                }
                .pickerStyle(.segmented)
                .onChange(of: model.settings.soundTheme) { _, _ in preview() }

                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $model.settings.soundVolume, in: 0...1) { editing in
                        if !editing { preview() }
                    }
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .disabled(model.settings.soundTheme == .off)
            }

            Section(L.t(.recordingSection, lang)) {
                Picker(L.t(.microphone, lang), selection: $model.settings.inputDeviceUID) {
                    Text(L.t(.microphoneDefault, lang)).tag(String?.none)
                    ForEach(devices) { device in
                        Text(device.name).tag(Optional(device.uid))
                    }
                    if let uid = model.settings.inputDeviceUID, !devices.contains(where: { $0.uid == uid }) {
                        Text(L.t(.microphoneMissing, lang)).tag(Optional(uid))
                    }
                }
                Picker(L.t(.mediaWhileRecording, lang), selection: $model.settings.mediaWhileRecording) {
                    Text(L.t(.mediaPause, lang)).tag(MediaBehavior.pause)
                    Text(L.t(.mediaNothing, lang)).tag(MediaBehavior.nothing)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L.t(.pageSound, lang))
        .onAppear { devices = AudioDevices.inputs() }
    }

    private func preview() {
        SoundPlayer.play(.start, settings: model.settings)
    }
}

// MARK: General

/// Text polish (R58, 0.7.4): no switch, no description; the polish model's status while it is not ready, then the
/// editable instruction with a counter and «Reset to default», and «Copy setup prompt» (a prompt for a chatbot that
/// writes the instruction with the user).
private struct PolishSection: View {
    @ObservedObject var model: SettingsModel
    @State private var copied = false

    var body: some View {
        let lang = model.settings.language
        let text = model.settings.polishInstructionText
        Section {
            if model.polishState.showsStatusInSettings { PolishModelStatus(state: model.polishState, lang: lang) { model.retryPolish() } }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L.t(.polishInstruction, lang))
                    Spacer()
                    Text(L.f(.polishInstructionCount, lang, text.count, PolishPrompt.maxInstructionLength))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Button(L.t(.polishInstructionReset, lang)) { model.settings.resetPolishInstruction() }
                        .disabled(model.settings.polishInstruction == nil)
                }
                TextEditor(text: Binding(get: { text }, set: { model.settings.setPolishInstruction($0) }))
                    .font(.callout)
                    .frame(minHeight: 110, maxHeight: 180)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityLabel(L.t(.polishInstruction, lang))
            }
            VStack(alignment: .leading, spacing: 4) {
                Button(L.t(.polishSetupCopy, lang)) {
                    PolishSetupPrompt.copy(for: model.settings) { prompt in
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(prompt, forType: .string)
                    }
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(4))
                        copied = false
                    }
                }
                if copied {
                    Text(L.t(.polishSetupCopied, lang)).font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L.t(.textPolish, lang))
        }
    }
}

/// «Text polish model» while it is not ready: progress, waiting, loading, or the error with «Retry».
private struct PolishModelStatus: View {
    let state: PolishState
    let lang: AppLanguage
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(OnboardingChecklist.polishTitle(lang))
                if let detail = state.detail(lang) {
                    Text(detail).font(.caption)
                        .foregroundStyle(state.isFailure ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }
            Spacer()
            switch state {
            case .downloading(let p):
                ProgressView(value: p).frame(width: 120).accessibilityLabel(L.t(.polishProgressLabel, lang))
            case .loading:
                ProgressView().controlSize(.small)
            default:
                if state.canRetry { Button(L.t(.polishRetry, lang), action: onRetry) }
            }
        }
    }
}

/// The speech model's line under its picker while it is not ready (0.7.8): progress, or the error with «Retry».
private struct SpeechModelStatus: View {
    let status: ModelStatus
    let detail: String
    let lang: AppLanguage
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(detail).font(.caption)
                .foregroundStyle(status.canRetry ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            Spacer()
            switch status {
            case .loading(let p) where p > 0 && p < 1:
                ProgressView(value: p).frame(width: 120).accessibilityLabel(detail)
            case .loading:
                ProgressView().controlSize(.small)
            case .failed:
                Button(L.t(.polishRetry, lang), action: onRetry)
            case .ready:
                EmptyView()
            }
        }
    }
}

/// «Recognition languages» (R57): the primary language and the second one, or «None» (R61, 0.8.2; was: a checkbox per
/// language). The second list leaves out the primary language; choosing the second one as primary swaps them.
private struct RecognitionLanguagesSection: View {
    @ObservedObject var model: SettingsModel
    let speechModel: SpeechModel
    let lang: AppLanguage

    var body: some View {
        let primary = model.settings.primaryLanguage(for: speechModel) ?? speechModel.languages[0]
        Section {
            Picker(L.t(.primaryLanguage, lang), selection: Binding(
                get: { primary },
                set: { model.settings.setPrimaryLanguage($0, for: speechModel) })) {
                ForEach(speechModel.languages, id: \.self) { code in
                    Text(RecognitionLanguage.name(code)).tag(code)
                }
            }
            Picker(L.t(.secondaryLanguage, lang), selection: Binding<String?>(
                get: { model.settings.secondaryLanguage(for: speechModel) },
                set: { model.settings.setSecondaryLanguage($0, for: speechModel) })) {
                Text(L.t(.noSecondaryLanguage, lang)).tag(String?.none)
                ForEach(speechModel.languages.filter { $0 != primary }, id: \.self) { code in
                    Text(RecognitionLanguage.name(code)).tag(String?.some(code))
                }
            }
        } header: {
            Text(L.t(.recognitionLanguages, lang))
        } footer: {
            Text(L.t(.recognitionLanguagesHint, lang)).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct GeneralPage: View {
    @ObservedObject var model: SettingsModel
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginError: String?

    var body: some View {
        let lang = model.settings.language
        Form {
            Section {
                Picker(L.t(.language, lang), selection: $model.settings.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Text(language.nativeName).tag(language)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                // One row; when the chosen model's name doesn't fit next to the label (narrow window, Russian), the
                // list goes under the label instead of truncating the name (0.7.8).
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(L.t(.speechModel, lang))
                        Spacer()
                        speechModelPicker(lang).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L.t(.speechModel, lang))
                        speechModelPicker(lang)
                    }
                }
                // The model is chosen only here (0.7.8, no menu submenu), so its download and error are shown here.
                if let detail = model.speechModelStatus.settingsDetail(lang) {
                    SpeechModelStatus(status: model.speechModelStatus, detail: detail, lang: lang) {
                        model.retrySpeechModel()
                    }
                }
            }

            // R57, R61: tinyasr only; Parakeet has no language option.
            if !model.settings.speechModel.languages.isEmpty {
                RecognitionLanguagesSection(model: model, speechModel: model.settings.speechModel, lang: lang)
            }

            // R58 (0.7.4): polish is always on; nothing about it on Intel Macs.
            if model.polishState != .unsupported {
                PolishSection(model: model)
            }

            Section(L.t(.recordingWindowSection, lang)) {
                Picker(L.t(.recordingWindowLabel, lang), selection: $model.settings.recordingWindow) {
                    Text(L.t(.windowBar, lang)).tag(RecordingWindowStyle.bar)
                    Text(L.t(.windowNone, lang)).tag(RecordingWindowStyle.none)
                }
                .pickerStyle(.segmented)
            }

            Section(L.t(.applicationSection, lang)) {
                Toggle(L.t(.launchAtLogin, lang), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        loginError = LaunchAtLogin.set(enabled)
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.orange)
                }
                // R54 (0.8.4): the second Text is the grouped form's grey subtitle under the title.
                Toggle(isOn: $model.settings.installUpdatesAutomatically) {
                    Text(L.t(.installUpdatesAutomatically, lang))
                    Text(L.t(.installUpdatesAutomaticallyHint, lang))
                }
                // One row; in a narrow window (Russian) two rows instead of truncated titles.
                ViewThatFits(in: .horizontal) {
                    HStack { fileButtons(GeneralFileButton.allCases, lang) }
                    VStack(alignment: .leading) {
                        HStack { fileButtons([.openLog, .openHistory], lang) }
                        HStack { fileButtons([.openDataFolder], lang) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(L.t(.pageGeneral, lang))
        .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }
    }

    private func speechModelPicker(_ lang: AppLanguage) -> some View {
        Picker(L.t(.speechModel, lang), selection: $model.settings.speechModel) {
            ForEach(SpeechModel.allCases, id: \.self) { speechModel in
                Text(speechModel.title(lang)).tag(speechModel)
            }
        }
        .labelsHidden()  // the label is the Text next to it or above it (VoiceOver still reads it)
    }

    private func fileButtons(_ buttons: [GeneralFileButton], _ lang: AppLanguage) -> some View {
        ForEach(buttons) { button in
            Button(button.title(lang)) { Self.open(button) }.fixedSize()
        }
    }

    private static func open(_ button: GeneralFileButton) {
        switch button {
        case .openLog: NSWorkspace.shared.open(Log.url)
        case .openHistory:  // as the menu item did before 0.7.7: nothing to open before the first dictation
            if FileManager.default.fileExists(atPath: AppPaths.history.path) { NSWorkspace.shared.open(AppPaths.history) }
        case .openDataFolder: NSWorkspace.shared.open(AppPaths.support)
        }
    }
}
