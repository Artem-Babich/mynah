// SPDX-License-Identifier: GPL-3.0-or-later
// User story: I pick the speech model from a list — Parakeet v3 (default) or a small tinyasr
// model for my languages. A tinyasr model is not inside the app: it is downloaded the first time
// I choose it, from the exact tinyasr version the app was built with, and checked before use.
// My choice is remembered across restarts; older or unknown values fall back to Parakeet.
// (R1, R47, R48)

import Foundation
import Testing
@testable import MynahCore

@Suite("Speech models: list and downloads")
struct SpeechModelTests {
    @Test("Parakeet v3 stays the default model")
    func defaultModel() {
        #expect(AppSettings().speechModel == .parakeetV3)
        #expect(SpeechModel.default == .parakeetV3)
    }

    @Test("the list offers Parakeet v3 first, then tinyasr en-ru-uk and tinyasr bg-sr-hr-bs-sl-mk")
    func list() {
        #expect(SpeechModel.allCases == [.parakeetV3, .tinyasrEnRuUk, .tinyasrBgSrHrBsSlMk])
        #expect(SpeechModel.parakeetV3.engine == .parakeet)
        #expect(SpeechModel.tinyasrEnRuUk.engine == .tinyasr)
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.engine == .tinyasr)
    }

    @Test("every model has a name in English and Russian that mentions its languages")
    func titles() {
        for model in SpeechModel.allCases {
            #expect(!model.title(.en).isEmpty)
            #expect(!model.title(.ru).isEmpty)
        }
        #expect(SpeechModel.tinyasrEnRuUk.title(.en).contains("Russian"))
        #expect(SpeechModel.tinyasrEnRuUk.title(.ru).contains("русский"))
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.title(.en).contains("Serbian"))
    }

    // User story (0.7.9): the name of the six-language tinyasr model fits the model list in Settings (usual and
    // narrow window) and in Welcome, in English and Russian. It says how many languages there are and names the
    // first three; the checkboxes under the list name all six.
    @Test("the bg-sr-hr-bs-sl-mk model is named by its language count and first three languages, not all six")
    func shortSixLanguageTitle() {
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.title(.en) == "tinyasr — 6 languages: Bulgarian, Serbian, Croatian…")
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.title(.ru) == "tinyasr — 6 языков: болгарский, сербский, хорватский…")
    }

    @Test("no model name is longer than 55 characters, so each fits the Settings list and Welcome")
    func titlesFit() {
        for model in SpeechModel.allCases {
            for lang in AppLanguage.allCases {
                #expect(model.title(lang).count <= 55, "\(model.title(lang))")
            }
        }
    }

    @Test("Parakeet is fetched by FluidAudio, so Mynah downloads no files for it")
    func parakeetFiles() {
        #expect(SpeechModel.parakeetV3.files.isEmpty)
    }

    @Test("a tinyasr model needs its recognizer file and the shared Silero VAD file")
    func tinyasrFiles() {
        #expect(SpeechModel.tinyasrEnRuUk.files.map(\.name) == ["en-ru-uk.tzf", "silero_vad.onnx"])
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.files.map(\.name) == ["bg-sr-hr-bs-sl-mk.tzf", "silero_vad.onnx"])
    }

    @Test("tinyasr files come over HTTPS from the same tinyasr commit as the vendored library, each with a SHA-256")
    func pinnedSource() throws {
        let vendored = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("vendor/tinyasr/VENDORED_COMMIT"),
            encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(TinyASRSource.commit == vendored)
        for model in SpeechModel.allCases {
            for file in model.files {
                #expect(file.url.scheme == "https")
                #expect(file.url.path.contains(TinyASRSource.commit))
                #expect(file.url.lastPathComponent == file.name + ".gz")
                #expect(file.sha256.count == 64 && file.sha256.allSatisfy(\.isHexDigit))
            }
        }
    }

    @Test("tinyasr files are kept in Application Support/Mynah/Models/tinyasr")
    func storage() {
        let support = URL(fileURLWithPath: "/Users/me/Library/Application Support/Mynah")
        #expect(ModelStorage.directory(for: .tinyasrEnRuUk, support: support).path
            == "/Users/me/Library/Application Support/Mynah/Models/tinyasr")
    }

    @Test("the download size shown to the user covers every file of the model")
    func downloadSize() {
        #expect(SpeechModel.tinyasrEnRuUk.downloadMB == 35)
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.downloadMB == 39)
    }
}

@Suite("Speech models: the choice is remembered")
struct SpeechModelSettingsTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("mynah-model-\(UUID().uuidString)")
            .appendingPathComponent("settings.json")
    }

    private func write(_ json: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
    }

    @Test("the chosen model is saved and survives a restart")
    func persisted() throws {
        let url = tempFile()
        let store = SettingsStore(fileURL: url)
        var s = store.settings
        s.speechModel = .tinyasrEnRuUk
        try store.update(s)
        #expect(SettingsStore(fileURL: url).settings.speechModel == .tinyasrEnRuUk)
    }

    @Test("a settings file from before the model list existed uses Parakeet")
    func olderFile() throws {
        let url = tempFile()
        try write(#"{"soundTheme":"soft"}"#, to: url)
        let s = SettingsStore(fileURL: url).settings
        #expect(s.speechModel == .parakeetV3)
        #expect(s.soundTheme == .soft)
    }

    @Test("an unknown model id (e.g. written by a newer version) falls back to Parakeet and keeps the other settings")
    func unknownModel() throws {
        let url = tempFile()
        try write(#"{"speechModel":"some-future-model","soundTheme":"off"}"#, to: url)
        let s = SettingsStore(fileURL: url).settings
        #expect(s.speechModel == .parakeetV3)
        #expect(s.soundTheme == .off)
    }
}
