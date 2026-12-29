// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import AppKit
import Combine
import MynahCore
import MynahEngine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Status: Equatable {
        case loading(Double), ready, recording, transcribing, error(ErrorKind, String)
    }

    private enum ErrorKind: Equatable {
        case model, microphone, accessibility, transcription
    }

    private enum HotkeyID {
        static let toggle: UInt32 = 1
        static let cancel: UInt32 = 2
        static let pushToTalk: UInt32 = 3
        static let send: UInt32 = 4
    }

    private var statusItem: NSStatusItem!
    private var hotkeys: GlobalHotkey!
    private var gesture = HotkeyGesture(holdThreshold: 0.4)
    private let recorder = AudioRecorder()
    /// The chosen speech model (R47) and its engine; replaced when another model is chosen.
    private var activeModel: SpeechModel = .default
    private var engine: any SpeechEngine = ParakeetEngine()
    private var modelSwitch = ModelSwitch()
    /// Bumped on every load, so progress/results of a load that was superseded are ignored.
    private var loadGeneration = 0
    private let loads = ModelLoadQueue()
    private let policy = RecordingPolicy(minimumDuration: 0.3)
    private let settingsModel = SettingsModel()
    private lazy var polish = PolishController { [weak self] state in self?.settingsModel.polishState = state }
    private let historyModel = HistoryModel()
    private lazy var settingsWindow = SettingsWindowController(settings: settingsModel, history: historyModel)
    private lazy var welcomeWindow = WelcomeWindowController(settings: settingsModel) { [weak self] in
        self?.settingsWindow.show()
    }
    private var status: Status = .loading(0) {
        didSet {
            refreshIcon()
            syncWelcomeModel()
            // The polish model downloads after the speech model (0.7.3), so dictation is available first.
            if case .loading = status {} else { polish.speechModelSettled = true }
            if isBusy(oldValue), !isBusy(status) {
                DispatchQueue.main.async { [weak self] in self?.applyPendingModel() }
            }
        }
    }
    private let overlay = OverlayPanel()
    private var updater: Updater!
    private let media = MediaController()
    private var liveStarter: LiveStarter?
    private var liveSession: LivePreview?
    /// Polish passes over the live text while dictating (R58); only with polish on and the model ready.
    private var livePolish: LivePolishLoop?
    private var livePolishPasses = 0
    /// The app and window focused when this recording started, and the earlier text in that window for polish (R60).
    private var recordingTarget: (bundleID: String?, windowTitle: String?) = (nil, nil)
    private var polishContext = PolishContext.none
    private var contextGate = PolishContextGate(context: "")
    private var contextWarmup: Task<Void, Never>?
    /// This dictation recognized and polished in pieces while recording (0.7.4).
    private var pipeline: DictationPipeline?
    /// The bar: text recognized and polished in pieces so far, and the live stream's latest text.
    private var committedText = ""
    private var streamText = ""
    /// Media was handed to MediaController for this recording (setting is read once at start).
    private var mediaEngaged = false
    /// Always-on hotkeys that another app already owns.
    private var hotkeyWarning: String?
    private var cancellables = Set<AnyCancellable>()

    private var settings: AppSettings { settingsModel.settings }

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.info("launch \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
        updater = Updater(installsAutomatically: settings.installUpdatesAutomatically)
        updater.onNoticeChange = { [weak self] in self?.refreshIcon() }
        updater.activity = { [weak self] in self?.activity ?? .idle }
        L.current = settings.language
        migrateRecognitionLanguages()
        NSApp.mainMenu = Self.makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshIcon()

        hotkeys = GlobalHotkey { [weak self] id, pressed in self?.onHotkey(id: id, pressed: pressed) }
        registerAlwaysOnHotkeys(settings, capturing: false)

        // @Published emits the NEW value before the property changes, so use the emitted value.
        settingsModel.$settings
            .dropFirst()
            .map { [$0.toggleHotkey, $0.pushToTalkHotkey] }
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.registerAlwaysOnHotkeys(self.settings, capturing: self.settingsModel.isCapturingShortcut)
                }
            }
            .store(in: &cancellables)
        settingsModel.$settings
            .dropFirst()
            .map(\.language)
            .removeDuplicates()
            .sink { language in
                L.current = language
                NSApp.mainMenu = Self.makeMainMenu()
            }
            .store(in: &cancellables)
        settingsModel.$settings
            .dropFirst()
            .map(\.speechModel)
            .removeDuplicates()
            .sink { [weak self] model in
                guard let self else { return }
                if let next = self.modelSwitch.request(model, active: self.activeModel, busy: self.isBusy(self.status)) {
                    self.switchModel(to: next)
                }
            }
            .store(in: &cancellables)
        // Recognition languages apply to the next dictation, without reloading the model (R57).
        settingsModel.$settings
            .dropFirst()
            .removeDuplicates { $0.recognitionLanguages == $1.recognitionLanguages }
            .sink { [weak self] settings in
                guard let self else { return }
                self.engine.setLanguages(settings.languages(for: self.activeModel))
            }
            .store(in: &cancellables)
        settingsModel.$settings
            .dropFirst()
            .map(\.installUpdatesAutomatically)
            .removeDuplicates()
            .sink { [weak self] on in self?.updater.setInstallsAutomatically(on) }
            .store(in: &cancellables)
        settingsModel.retryPolish = { [weak self] in self?.polish.retry() }
        settingsModel.retrySpeechModel = { [weak self] in
            guard let self, case .error(.model, _) = self.status else { return }
            self.switchModel(to: self.activeModel)  // a fresh engine, downloading again from where it can
        }
        // Text polish (R58) is always on (0.7.4): the model downloads after the speech model and loads.
        DispatchQueue.main.async { [weak self] in self?.polish.apply(enabled: true) }
        // The polish instruction (R58): evaluated ahead once typing pauses.
        settingsModel.$settings
            .map(\.polishStyle)
            .removeDuplicates()
            .debounce(for: .milliseconds(600), scheduler: RunLoop.main)
            .sink { [weak self] style in self?.polish.setStyle(style) }
            .store(in: &cancellables)
        settingsModel.$isCapturingShortcut
            .dropFirst()
            .sink { [weak self] capturing in
                guard let self else { return }
                self.registerAlwaysOnHotkeys(self.settings, capturing: capturing)
            }
            .store(in: &cancellables)

        // Permissions are requested one at a time from the Welcome checklist, never both at launch.
        if OnboardingChecklist.shouldShowAtLaunch(
            completed: settings.onboardingCompleted,
            microphone: WelcomeModel.currentMicrophone(),
            accessibility: Paster.isTrusted) {
            welcomeWindow.show()
        }

        activeModel = settings.speechModel
        engine = SpeechEngines.make(activeModel, support: AppPaths.support)
        engine.setLanguages(settings.languages(for: activeModel))
        startLoading()
    }

    /// Quit waits for the polish model to be freed (llama.cpp's Metal backend asserts at exit otherwise).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await polish.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// R61 (0.8.2), once: the checked recognition languages become a primary and a second language; Russian is primary
    /// when checked and the interface is Russian or the history is mostly Cyrillic.
    private func migrateRecognitionLanguages() {
        var migrated = settings
        let cyrillic = RecognitionLanguageMigration.mostlyCyrillic(historyModel.entries.map(\.text))
        guard migrated.migrateRecognitionLanguages(historyMostlyCyrillic: cyrillic) else { return }
        settingsModel.settings = migrated
        Log.info("recognition languages migrated (history mostly Cyrillic: \(cyrillic ? "yes" : "no")): "
            + SpeechModel.allCases.filter { !$0.languages.isEmpty }
            .map { "\($0.rawValue) \(migrated.languages(for: $0).joined(separator: ","))" }.joined(separator: "; "))
    }

    private func startLoading() {
        loads.start { [weak self] in await self?.loadModel() }
    }

    /// The Welcome checklist and Settings → General (0.7.8) mirror the model download.
    private func syncWelcomeModel() {
        let model: ModelStatus
        switch status {
        case .loading(let p): model = .loading(p)
        case .error(.model, let message): model = .failed(message)
        case .ready, .recording, .transcribing, .error: model = .ready
        }
        welcomeWindow.model.model = model
        if settingsModel.speechModelStatus != model { settingsModel.speechModelStatus = model }
    }

    private func loadModel() async {
        loadGeneration += 1
        let generation = loadGeneration
        let engine = self.engine
        let model = activeModel
        do {
            let t0 = Date()
            try await engine.load { [weak self] p in
                Task { @MainActor in
                    guard let self, generation == self.loadGeneration else { return }
                    self.status = .loading(p)
                }
            }
            let starter = await engine.liveStarter()
            guard generation == loadGeneration else { return }
            Log.info(String(format: "model %@ loaded in %.1fs", model.rawValue, Date().timeIntervalSince(t0)))
            liveStarter = starter
            status = .ready
        } catch {
            guard generation == loadGeneration else { return }
            Log.info("model \(model.rawValue) load failed: \(error)")
            status = .error(.model, error.localizedDescription)
        }
    }

    private func isBusy(_ status: Status) -> Bool { status == .recording || status == .transcribing }

    /// What an automatic update waits for (0.8.4): a dictation (recording through paste), a model download or load,
    /// the Settings or Welcome window on screen.
    private var activity: AppActivity {
        var downloading = false
        if case .loading = status { downloading = true }
        switch settingsModel.polishState {
        case .downloading, .loading: downloading = true
        default: break
        }
        return AppActivity(dictating: isBusy(status), downloadingModel: downloading,
                           windowOpen: settingsWindow.isVisible || welcomeWindow.isVisible)
    }

    /// Unloads the current model and loads (downloading if needed) `model` (R49).
    private func switchModel(to model: SpeechModel) {
        Log.info("switch model \(activeModel.rawValue) → \(model.rawValue)")
        activeModel = model
        engine = SpeechEngines.make(model, support: AppPaths.support)
        engine.setLanguages(settings.languages(for: model))
        liveStarter = nil
        status = .loading(0)
        startLoading()
    }

    /// A model chosen during a dictation is loaded once it is finished.
    private func applyPendingModel() {
        guard !isBusy(status), let next = modelSwitch.finished(active: activeModel) else { return }
        switchModel(to: next)
    }

    // MARK: hotkeys

    /// Toggle + push-to-talk are always on (paused while a shortcut is being recorded in Settings).
    private func registerAlwaysOnHotkeys(_ s: AppSettings, capturing: Bool) {
        hotkeys.unregister(id: HotkeyID.toggle)
        hotkeys.unregister(id: HotkeyID.pushToTalk)
        guard !capturing else { return }
        var taken: [String] = []
        for (id, key) in [(HotkeyID.toggle, s.toggleHotkey), (HotkeyID.pushToTalk, s.pushToTalkHotkey)] {
            guard let key else { continue }
            if !hotkeys.register(id: id, keyCode: key.keyCode, modifiers: key.modifiers) { taken.append(key.label) }
        }
        hotkeyWarning = taken.isEmpty ? nil : taken.joined(separator: ", ")
        Log.info("hotkeys: toggle=\(s.toggleHotkey?.label ?? "-") ptt=\(s.pushToTalkHotkey?.label ?? "-") taken=\(taken)")
    }

    /// Cancel + Send exist only while recording, so bare keys like Esc don't hijack typing.
    private func registerRecordingHotkeys() {
        if let key = settings.cancelHotkey {
            hotkeys.register(id: HotkeyID.cancel, keyCode: key.keyCode, modifiers: key.modifiers)
        }
        if let key = settings.sendHotkey {
            hotkeys.register(id: HotkeyID.send, keyCode: key.keyCode, modifiers: key.modifiers)
        }
    }

    private func unregisterRecordingHotkeys() {
        hotkeys.unregister(id: HotkeyID.cancel)
        hotkeys.unregister(id: HotkeyID.send)
    }

    private func onHotkey(id: UInt32, pressed: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let action: HotkeyAction
        switch (id, pressed) {
        case (HotkeyID.toggle, true): action = gesture.keyDown(at: now)
        case (HotkeyID.toggle, false): action = gesture.keyUp(at: now)
        case (HotkeyID.pushToTalk, true): action = gesture.pushToTalkDown()
        case (HotkeyID.pushToTalk, false): action = gesture.pushToTalkUp()
        case (HotkeyID.cancel, true): action = gesture.cancel()
        case (HotkeyID.send, true): action = gesture.send()
        default: action = .none
        }
        handle(action)
    }

    private func handle(_ action: HotkeyAction) {
        switch action {
        case .start: startRecording()
        case .stop: stopRecording(send: false)
        case .send: stopRecording(send: true)
        case .cancel: cancelRecording()
        case .none: break
        }
    }

    // MARK: recording

    private func startRecording() {
        guard status != .transcribing, engineReadyOrBeep() else {
            _ = gesture.cancel()
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        recordingTarget = (front?.bundleIdentifier, front.flatMap(Paster.focusedWindowTitle(of:)))
        polishContext = PolishContext.pick(from: historyModel.entries, bundleID: recordingTarget.bundleID,
                                           windowTitle: recordingTarget.windowTitle, now: Date())
        contextGate = PolishContextGate(context: polishContext.text)
        pipeline = makePipeline()
        startLivePreview()
        do {
            try recorder.start(deviceUID: settings.inputDeviceUID)
            if settings.recordingWindow == .bar {
                overlay.showRecording()
                overlay.state.recognizing = liveSession != nil
            }
            mediaEngaged = settings.mediaWhileRecording == .pause
            if mediaEngaged { media.recordingStarted() }
            registerRecordingHotkeys()
            SoundPlayer.play(.start, settings: settings)
            status = .recording
            contextWarmup = polish.warm(style: settings.polishStyle, gate: contextGate)
            Log.info("recording start, polish \(polishContext.logDescription)")
        } catch {
            _ = gesture.cancel()
            endLivePreview()
            pipeline?.cancel()
            pipeline = nil
            Log.info("recording failed: \(error)")
            status = .error(.microphone, error.localizedDescription)
        }
    }

    private func engineReadyOrBeep() -> Bool {
        if case .loading = status { NSSound.beep(); return false }
        if case .error = status, !recorderCanRetry { NSSound.beep(); return false }
        return true
    }

    /// Mic errors are retryable; model errors are not.
    private var recorderCanRetry: Bool {
        if case .error(.microphone, _) = status { return true }
        return false
    }

    /// Recognizes and polishes the dictation in pieces at pauses while recording (R58, 0.7.4), so at stop only the
    /// speech after the last pause is left.
    private func makePipeline() -> DictationPipeline {
        let engine = engine
        let replacements = settings.replacements
        let polisher = polish.polisher
        let style = settings.polishStyle
        let gate = contextGate
        let pipeline = DictationPipeline(
            recognize: { try await engine.recognize(samples: $0) },
            prepare: { raw in
                TranscriptCleaner.clean(raw).flatMap { TranscriptCleaner.clean(VocabularyReplacer.apply($0, replacements)) }
            },
            markedPolish: { [controller = polish] text, dictation, uncertain in
                let enabled = await controller.state == .ready
                let context = gate.context  // "" after a stop that came before the context was evaluated
                return await PolishStep.run(
                    text, enabled: enabled, protected: replacements.map(\.to), allowStyleChanges: style.allowStyleChanges,
                    context: context, dictation: dictation, uncertain: uncertain,
                    onLanguageChange: { Log.info("polish rejected: the language changed, \(text.count) chars pasted as recognized") }
                ) {
                    try await polisher.polish($0, style: style, context: context, dictation: dictation)
                }
            })
        pipeline.onProgress = { [weak self] committed, _ in
            guard let self, self.status == .recording else { return }
            self.committedText = committed
            self.showLive()
        }
        return pipeline
    }

    /// Live text + level meter in the bar: the pieces recognized and polished so far, then the live stream's newer
    /// words (polished on the fly when polish is on: only these words, not the whole dictation).
    private func startLivePreview() {
        let showBar = settings.recordingWindow == .bar
        let replacements = settings.replacements
        livePolish = nil
        livePolishPasses = 0
        committedText = ""
        streamText = ""
        if showBar, polish.state == .ready {
            let polisher = polish.polisher
            let style = settings.polishStyle
            let context = polishContext.text  // live passes end at stop, so they may wait for the evaluation
            // This dictation's polished text so far (0.8.3), the same the pipeline's next pass gets: the passes share
            // the model's cache.
            livePolish = LivePolishLoop(
                protected: replacements.map(\.to),
                allowStyleChanges: style.allowStyleChanges, context: context,
                dictation: { [weak self] in self?.pipeline?.dictationContext() ?? "" },
                polish: { try await polisher.polish($0, style: style, context: context, dictation: $1) },
                show: { [weak self] tail in self?.showBar(tail) },
                busy: { [weak self] running in
                    self?.overlay.state.polishing = running
                    if running { self?.livePolishPasses += 1 }
                })
        }
        let session = showBar ? liveStarter?({ [weak self] text in
            Task { @MainActor in
                guard let self, self.status == .recording, !text.isEmpty else { return }
                self.streamText = TranscriptCleaner.clean(text)
                    .flatMap { TranscriptCleaner.clean(VocabularyReplacer.apply($0, replacements)) } ?? ""
                self.showLive()
            }
        }) : nil
        liveSession = session
        let pipeline = pipeline
        recorder.onChunk = { [weak self] buffer, chunk in
            session?.feed(buffer)
            let samples = Array(chunk)
            let level = showBar ? AudioLevel.normalized(samples: samples) : 0
            // In order, on the main thread (Task order is not guaranteed).
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    pipeline?.append(samples)
                    if showBar { self?.overlay.state.level = level }
                }
            }
        }
    }

    /// The stream's words after the pieces already recognized go to the live polish loop (or straight to the bar).
    private func showLive() {
        let tail = LiveTranscript.tail(afterWords: pipeline?.recognizedWords ?? [], in: streamText)
        if let live = livePolish, !tail.isEmpty { live.update(tail) } else { showBar(tail) }
    }

    private func showBar(_ tail: String) {
        overlay.state.text = [committedText, tail].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func endLivePreview() {
        livePolish?.stop()
        overlay.state.recognizing = false
        recorder.onChunk = nil
        if let session = liveSession { Task { await session.stop() } }
        liveSession = nil
    }

    private func releaseMedia() {
        if mediaEngaged { media.recordingEnded() }
        mediaEngaged = false
    }

    private func cancelRecording() {
        contextWarmup?.cancel()
        contextWarmup = nil
        _ = recorder.stop()
        pipeline?.cancel()
        pipeline = nil
        releaseMedia()
        endLivePreview()
        livePolish = nil
        overlay.hide()
        unregisterRecordingHotkeys()
        SoundPlayer.play(.cancel, settings: settings)
        status = .ready
        Log.info("recording cancelled")
    }

    private func stopRecording(send: Bool) {
        let stoppedAt = Date()
        let samples = recorder.stop()
        let pipeline = pipeline
        self.pipeline = nil
        let liveText = streamText  // what the live bar heard, for the log (0.8.6)
        releaseMedia()
        endLivePreview()
        unregisterRecordingHotkeys()
        livePolish = nil
        if contextGate.recordingStopped() { contextWarmup?.cancel() }  // R60: the paste does not wait for it
        contextWarmup = nil
        let targetApp = NSWorkspace.shared.frontmostApplication
        // The window title is kept only when the text goes into the app that was focused at the start (R60).
        let windowTitle = recordingTarget.bundleID == targetApp?.bundleIdentifier ? recordingTarget.windowTitle : nil
        let context = polishContext
        let duration = RecordingPolicy.duration(sampleCount: samples.count, sampleRate: SpeechEngines.sampleRate)
        Log.info(String(format: "recording stop %.2fs send=%@", duration, send ? "yes" : "no"))
        guard let pipeline, policy.shouldTranscribe(sampleCount: samples.count, sampleRate: SpeechEngines.sampleRate) else {
            pipeline?.cancel()
            overlay.hide()
            status = .ready
            return
        }
        SoundPlayer.play(.stop, settings: settings)
        overlay.showTranscribing()
        status = .transcribing
        Task {
            await transcribe(pipeline, samples, duration: duration, send: send, targetApp: targetApp, windowTitle: windowTitle,
                             context: context, stoppedAt: stoppedAt, liveText: liveText)
        }
    }

    private func transcribe(
        _ pipeline: DictationPipeline, _ samples: [Float], duration: TimeInterval, send: Bool,
        targetApp: NSRunningApplication?, windowTitle: String?, context: PolishContext, stoppedAt: Date, liveText: String
    ) async {
        overlay.state.recognizing = true
        defer { overlay.state.recognizing = false }
        let result: DictationPipeline.Result
        do {
            result = try await pipeline.finish(samples)
        } catch {
            Log.info("transcription failed: \(error)")
            overlay.hide()
            status = .error(.transcription, error.localizedDescription)
            return
        }
        // R58: the text before pasting, after vocabulary replacements (so the model sees the user's terms and the
        // guard keeps them); while the model is not ready the recognized text is pasted.
        Log.info(String(
            format: "stop→text %.2fs for %.1fs audio, %d chars: silence cut %.1fs, recognition after stop %.2fs "
                + "(tail %.1fs, %d words; %d pieces while recording%@), polish %@ after stop %.2fs: reused %d chars, new %d chars, "
                + "live passes %d, %@",
            Date().timeIntervalSince(stoppedAt), duration, result.text.count, result.trimmed, result.sttSeconds,
            result.tailSeconds, result.tailWords,
            result.piecesBeforeStop, result.fallback ? ", one-pass fallback" : "", result.outcome.rawValue, result.polishSeconds,
            result.reusedChars, result.newChars, livePolishPasses, context.logDescription))
        // What was in flight at the stop and what each piece gave, without the text (0.8.6: to trace a lost phrase).
        Log.info("stop: " + result.diagnostics(
            liveWordsAfterPieces: pipeline.liveWordsAfterPieces(in: liveText, restWords: result.tailWords)))
        overlay.hide()
        guard !result.text.isEmpty else {
            status = .ready
            return
        }
        let text = result.text
        let pasted = Paster.paste(text, pressReturn: send)
        Log.info(String(format: "stop→paste %.2fs", Date().timeIntervalSince(stoppedAt)))
        if !pasted { Log.info("no accessibility — text left on clipboard") }
        historyModel.add(HistoryEntry(
            date: Date(), text: text, audioDuration: duration,
            appBundleID: targetApp?.bundleIdentifier, appName: targetApp?.localizedName,
            unpolishedText: result.outcome == .polished && text != result.recognized ? result.recognized : nil,
            windowTitle: windowTitle))
        status = pasted ? .ready : .error(.accessibility, "")
    }

    // MARK: menu bar UI

    private func refreshIcon() {
        guard let button = statusItem?.button else { return }
        let (symbol, tint): (String, NSColor?) = {
            switch status {
            case .loading: return ("arrow.down.circle", nil)
            case .ready: return ("mic", nil)
            case .recording: return ("mic.fill", .systemRed)
            case .transcribing: return ("waveform", .systemBlue)
            case .error: return ("exclamationmark.triangle", .systemOrange)
            }
        }()
        // A scheduled check found an update (0.8.0): a dot on the icon, «⬆︎ Update to …» in the menu (0.8.7).
        let update = updater?.notice.version
        StatusIcon.apply(to: button, symbol: symbol, tint: tint, dot: update != nil,
                         accessibilityLabel: update.map { "Mynah, " + L.f(.menuUpdateAvailable, L.current, $0) } ?? "Mynah")
    }

    private var statusText: String {
        switch status {
        case .loading(let p): return p > 0 && p < 1
            ? L.f(.loadingModelPercent, L.current, Int(p * 100)) : L.t(.loadingModel)
        case .ready:
            let keys = [settings.toggleHotkey.map { L.f(.tapOrHold, L.current, $0.label) },
                        settings.pushToTalkHotkey.map { L.f(.holdOnly, L.current, $0.label) }].compactMap { $0 }
            return keys.isEmpty ? L.t(.readyNoHotkey) : L.f(.ready, L.current, keys.joined(separator: ", "))
        case .recording: return L.t(.recording)
        case .transcribing: return L.t(.transcribing)
        case .error(let kind, let detail):
            switch kind {
            case .model: return "⚠️ " + L.f(.errModel, L.current, detail)
            case .microphone: return "⚠️ " + L.f(.errMicrophone, L.current, detail)
            case .accessibility: return "⚠️ " + L.t(.errNoAccessibility)
            case .transcription: return "⚠️ " + L.f(.errTranscription, L.current, detail)
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        var hasError = false
        if case .error = status { hasError = true }
        let input = StatusMenu.Input(
            status: statusText, hotkeyWarning: hotkeyWarning, recent: historyModel.entries.prefix(10).map(\.text),
            accessibilityTrusted: Paster.isTrusted, hasError: hasError, polishFailed: polish.state.canRetry,
            update: updater.notice.version, installingUpdate: updater.notice.installing)
        for item in StatusMenu.items(input) { menu.addItem(menuItem(item)) }
    }

    /// The update item is drawn in the accent colour (0.8.7); the menu's highlight is that colour too, so while the
    /// pointer is on it the text turns to the usual highlighted-text colour.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for entry in menu.items {
            guard let action = entry.representedObject as? StatusMenu.Action, action.isHighlighted else { continue }
            entry.attributedTitle = highlightedTitle(entry.title, hovered: entry === item)
        }
    }

    private func highlightedTitle(_ title: String, hovered: Bool) -> NSAttributedString {
        let size = NSFont.menuFont(ofSize: 0).pointSize
        return NSAttributedString(string: title, attributes: [
            .font: NSFont.boldSystemFont(ofSize: size),
            .foregroundColor: hovered ? NSColor.selectedMenuItemTextColor : NSColor.controlAccentColor,
        ])
    }

    private func menuItem(_ item: StatusMenu.Item) -> NSMenuItem {
        switch item {
        case .info(let text):
            let info = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            info.isEnabled = false
            return info
        case .separator:
            return .separator()
        case .recent(let title, let text):
            let recent = NSMenuItem(title: title, action: #selector(copyEntry(_:)), keyEquivalent: "")
            recent.target = self
            recent.representedObject = text
            recent.toolTip = text
            return recent
        case .action(let action):
            let version = action == .updateInstallsSoon ? updater.notice.installing : updater.notice.version
            let entry = NSMenuItem(title: action.title(version: version), action: selector(action),
                                   keyEquivalent: action.keyEquivalent)
            entry.target = [.checkForUpdates, .update, .updateInstallsSoon].contains(action) ? updater : self
            if action.isHighlighted {  // bold, accent colour (0.8.7)
                entry.representedObject = action
                entry.attributedTitle = highlightedTitle(entry.title, hovered: false)
            }
            return entry
        }
    }

    private func selector(_ action: StatusMenu.Action) -> Selector {
        switch action {
        case .settings: return #selector(openSettings)
        case .howToUse: return #selector(openWelcome)
        // The update items bring up Sparkle's window for the update Mynah knows about.
        case .checkForUpdates, .update, .updateInstallsSoon: return #selector(Updater.checkForUpdates(_:))
        case .grantAccessibility: return #selector(openAccessibility)
        case .resetError: return #selector(clearError)
        case .quit: return #selector(quit)
        case .polishFailed: return #selector(openPolishSettings)
        }
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String { Paster.copy(text) }
    }

    @objc private func openSettings() { settingsWindow.show() }
    @objc private func openPolishSettings() { settingsWindow.show(page: StatusMenu.Action.polishFailed.opensPage) }

    @objc private func openWelcome() { welcomeWindow.show() }

    @objc private func openAccessibility() {
        Paster.requestAccessibility()
        welcomeWindow.model.openSystemSettings(for: .accessibility)  // with the guide next to it (R42)
    }

    @objc private func clearError() {
        Task {
            if await engine.isReady {
                await MainActor.run { status = .ready }
            } else {
                await MainActor.run {
                    status = .loading(0)
                    startLoading()
                }
            }
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// Menu-bar apps have no visible main menu, but text fields in Settings still need
    /// ⌘C/⌘V/⌘X/⌘A/⌘Z and ⌘W to close the window — those come from the (hidden) main menu.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L.t(.menuCloseWindow), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: L.t(.menuQuit), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L.t(.menuEdit))
        edit.addItem(withTitle: L.t(.menuUndo), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L.t(.menuRedo), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L.t(.menuCut), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L.t(.menuCopy), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L.t(.menuPaste), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L.t(.menuSelectAll), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}
