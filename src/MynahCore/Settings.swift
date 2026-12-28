// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public enum SoundEvent: Sendable { case start, stop, cancel }

public enum SoundTheme: String, Codable, CaseIterable, Sendable {
    case system, soft, off

    /// Name of a built-in macOS sound (`NSSound(named:)`), or nil for silence.
    public func soundName(for event: SoundEvent) -> String? {
        switch (self, event) {
        case (.system, .start): return "Tink"
        case (.system, .stop): return "Pop"
        case (.system, .cancel): return "Funk"
        case (.soft, .start): return "Morse"
        case (.soft, .stop): return "Purr"
        case (.soft, .cancel): return "Bottle"
        case (.off, _): return nil
        }
    }
}

/// What happens to playing media while recording.
public enum MediaBehavior: String, Codable, CaseIterable, Sendable { case pause, nothing }

/// Whether the live bar is shown while recording.
public enum RecordingWindowStyle: String, Codable, CaseIterable, Sendable { case bar, none }

public struct Replacement: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var from: String
    public var to: String

    public init(id: UUID = UUID(), from: String, to: String) {
        self.id = id
        self.from = from
        self.to = to
    }
}

/// All user settings. Defaults reproduce the behaviour from before settings existed.
public struct AppSettings: Equatable, Sendable {
    /// Tap = toggle, hold = push-to-talk. nil = disabled.
    public var toggleHotkey: Hotkey? = HotkeyConfig.dictate
    /// Dedicated push-to-talk: hold to record, release to stop.
    public var pushToTalkHotkey: Hotkey? = nil
    /// Captured only while recording.
    public var cancelHotkey: Hotkey? = HotkeyConfig.cancel
    /// During recording: stop, paste, press Return. Captured only while recording.
    public var sendHotkey: Hotkey? = nil
    public var soundTheme: SoundTheme = .system
    /// 0…1
    public var soundVolume: Double = 1.0
    /// CoreAudio device UID; nil = system default input.
    public var inputDeviceUID: String? = nil
    public var mediaWhileRecording: MediaBehavior = .pause
    public var recordingWindow: RecordingWindowStyle = .bar
    public var replacements: [Replacement] = []
    /// Interface language; English by default.
    public var language: AppLanguage = .en
    /// The Welcome checklist was finished or closed at least once.
    public var onboardingCompleted: Bool = false
    /// Speech model used for live preview and the pasted text (R47).
    public var speechModel: SpeechModel = .default
    /// Recognition languages per tinyasr model (key: model id); read via `languages(for:)` (R57). Since 0.8.2 (R61):
    /// the primary language, then the second one if chosen; until then the checked languages in the model's order.
    public var recognitionLanguages: [String: [String]] = [:]
    /// `recognitionLanguages` holds primary and second languages (migrated once from the checked ones, 0.8.2).
    public var recognitionLanguageRoles: Bool = false
    /// The user's polish instruction (2026-12-26); nil = the default one (`PolishPrompt.defaultInstruction`).
    /// Text polish itself has no setting (0.7.4, R58): it always runs where the model can (Apple Silicon).
    public var polishInstruction: String? = nil
    /// «Install updates automatically» (0.8.4, R54): Sparkle downloads updates and Mynah installs them when idle.
    public var installUpdatesAutomatically: Bool = false

    public init() {}

    /// What the instruction field shows: the user's text, or the default instruction until it is changed.
    public var polishInstructionText: String { polishInstruction ?? PolishPrompt.defaultInstruction }

    /// Typing in the instruction field: cut to the limit; the default text itself is stored as nil.
    public mutating func setPolishInstruction(_ text: String) {
        let cut = String(text.prefix(PolishPrompt.maxInstructionLength))
        polishInstruction = cut == PolishPrompt.defaultInstruction ? nil : cut
    }

    public mutating func resetPolishInstruction() { polishInstruction = nil }

    /// What the polish step uses (a blank instruction means the default one). With the built-in instruction only light
    /// corrections pass the guard; the user's own instruction may change the style (0.7.4: no separate switch).
    public var polishStyle: PolishStyle {
        let custom = PolishPrompt.sanitizeInstruction(polishInstruction ?? "")
        return PolishStyle(instruction: polishInstruction,
                           allowStyleChanges: !custom.isEmpty && custom != PolishPrompt.defaultInstruction)
    }
}

extension AppSettings: Codable {
    private enum Keys: String, CodingKey {
        case toggleHotkey, pushToTalkHotkey, cancelHotkey, sendHotkey, soundTheme, soundVolume,
            inputDeviceUID, mediaWhileRecording, recordingWindow, replacements, language, onboardingCompleted,
            speechModel, recognitionLanguages, recognitionLanguageRoles, polishInstruction, installUpdatesAutomatically
        // Read by nothing since 0.7.4 (polish has no switches): `textPolish`, `polishOnByDefault`, `polishAllowStyleChanges`.
    }

    // Every key is optional: files from older versions keep their values, new ones get defaults.
    // Hotkeys are stored as `null` when cleared, so "absent" (→ default) ≠ "null" (→ disabled).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let d = AppSettings()
        func hotkey(_ key: Keys, _ fallback: Hotkey?) throws -> Hotkey? {
            c.contains(key) ? try c.decodeIfPresent(Hotkey.self, forKey: key) : fallback
        }
        toggleHotkey = try hotkey(.toggleHotkey, d.toggleHotkey)
        pushToTalkHotkey = try hotkey(.pushToTalkHotkey, d.pushToTalkHotkey)
        cancelHotkey = try hotkey(.cancelHotkey, d.cancelHotkey)
        sendHotkey = try hotkey(.sendHotkey, d.sendHotkey)
        soundTheme = (try? c.decodeIfPresent(SoundTheme.self, forKey: .soundTheme)) ?? d.soundTheme
        soundVolume = (try? c.decodeIfPresent(Double.self, forKey: .soundVolume)) ?? d.soundVolume
        inputDeviceUID = try? c.decodeIfPresent(String.self, forKey: .inputDeviceUID)
        mediaWhileRecording = (try? c.decodeIfPresent(MediaBehavior.self, forKey: .mediaWhileRecording))
            ?? d.mediaWhileRecording
        recordingWindow = (try? c.decodeIfPresent(RecordingWindowStyle.self, forKey: .recordingWindow))
            ?? d.recordingWindow
        replacements = (try? c.decodeIfPresent([Replacement].self, forKey: .replacements)) ?? d.replacements
        language = (try? c.decodeIfPresent(AppLanguage.self, forKey: .language)) ?? d.language
        onboardingCompleted = (try? c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted)) ?? d.onboardingCompleted
        speechModel = (try? c.decodeIfPresent(SpeechModel.self, forKey: .speechModel)) ?? d.speechModel
        recognitionLanguages = (try? c.decodeIfPresent([String: [String]].self, forKey: .recognitionLanguages))
            ?? d.recognitionLanguages
        recognitionLanguageRoles = (try? c.decodeIfPresent(Bool.self, forKey: .recognitionLanguageRoles))
            ?? d.recognitionLanguageRoles
        polishInstruction = try? c.decodeIfPresent(String.self, forKey: .polishInstruction)
        installUpdatesAutomatically = (try? c.decodeIfPresent(Bool.self, forKey: .installUpdatesAutomatically))
            ?? d.installUpdatesAutomatically
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(toggleHotkey, forKey: .toggleHotkey)
        try c.encode(pushToTalkHotkey, forKey: .pushToTalkHotkey)
        try c.encode(cancelHotkey, forKey: .cancelHotkey)
        try c.encode(sendHotkey, forKey: .sendHotkey)
        try c.encode(soundTheme, forKey: .soundTheme)
        try c.encode(soundVolume, forKey: .soundVolume)
        try c.encode(inputDeviceUID, forKey: .inputDeviceUID)
        try c.encode(mediaWhileRecording, forKey: .mediaWhileRecording)
        try c.encode(recordingWindow, forKey: .recordingWindow)
        try c.encode(replacements, forKey: .replacements)
        try c.encode(language, forKey: .language)
        try c.encode(onboardingCompleted, forKey: .onboardingCompleted)
        try c.encode(speechModel, forKey: .speechModel)
        try c.encode(recognitionLanguages, forKey: .recognitionLanguages)
        try c.encode(recognitionLanguageRoles, forKey: .recognitionLanguageRoles)
        try c.encode(polishInstruction, forKey: .polishInstruction)
        try c.encode(installUpdatesAutomatically, forKey: .installUpdatesAutomatically)
    }
}

/// Settings persisted as JSON. Not thread-safe: use from one actor (main).
public final class SettingsStore {
    public private(set) var settings: AppSettings
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let loaded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = loaded
        } else {
            settings = AppSettings()
        }
    }

    public func update(_ settings: AppSettings) throws {
        self.settings = settings
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}
