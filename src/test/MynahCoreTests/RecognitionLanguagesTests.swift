// SPDX-License-Identifier: GPL-3.0-or-later
// User story: the tinyasr en-ru-uk model keeps hearing my Russian as Ukrainian. In Settings → General,
// under the speech model, I see «Recognition languages» with the chosen tinyasr model's languages: since 0.8.2
// a primary and a second language (R61; until 0.8.1 a checkbox per language). Mynah then recognises only in
// those languages, both in the live bar and in the pasted text, from the next dictation on — no restart. Each
// model keeps its own choice, so switching models back and forth loses nothing. Untouched settings take the
// model's first two languages; older settings files keep their checked languages as primary and second.
// Parakeet v3 has no language option, so it shows none. (R3, R57)

import Foundation
import Testing
@testable import MynahCore

@Suite("Recognition languages of tinyasr models")
struct RecognitionLanguagesTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("mynah-langs-\(UUID().uuidString)")
            .appendingPathComponent("settings.json")
    }

    @Test("tinyasr en-ru-uk offers English, Russian and Ukrainian, in the model's own order")
    func enRuUkLanguages() {
        #expect(SpeechModel.tinyasrEnRuUk.languages == ["en", "ru", "uk"])
    }

    @Test("tinyasr bg-sr-hr-bs-sl-mk offers its seven languages (Serbian in Cyrillic and in Latin script)")
    func bgLanguages() {
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.languages == ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"])
    }

    @Test("Parakeet v3 has no language option, so no checkboxes are shown for it")
    func parakeetHasNoLanguages() {
        #expect(SpeechModel.parakeetV3.languages.isEmpty)
        #expect(AppSettings().languages(for: .parakeetV3).isEmpty)
    }

    @Test("every language checkbox is labelled with the language's own name")
    func nativeNames() {
        #expect(RecognitionLanguage.name("en") == "English")
        #expect(RecognitionLanguage.name("ru") == "Русский")
        #expect(RecognitionLanguage.name("uk") == "Українська")
        for model in SpeechModel.allCases {
            let names = model.languages.map(RecognitionLanguage.name)
            #expect(names.allSatisfy { !$0.isEmpty })
            #expect(Set(names).count == names.count, "two checkboxes of \(model.rawValue) share a label")
        }
    }

    @Test("the block title and hint exist in English and Russian")
    func blockTexts() {
        #expect(L.t(.recognitionLanguages, .en) == "Recognition languages")
        #expect(L.t(.recognitionLanguages, .ru) == "Языки распознавания")
        #expect(L.t(.recognitionLanguagesHint, .en) != L.t(.recognitionLanguagesHint, .ru))
    }

    @Test("when I never chose, the model's first language is primary and its second one second (0.8.2, R61)")
    func defaultAllLanguages() {
        let settings = AppSettings()
        for model in SpeechModel.allCases {
            #expect(settings.languages(for: model) == Array(model.languages.prefix(2)))
        }
    }

    @Test("a settings file from before recognition languages existed opens without errors; with a Russian interface Russian is primary")
    func olderFileAllLanguages() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"speechModel":"tinyasr-en-ru-uk","language":"ru"}"#.utf8).write(to: url)
        let settings = SettingsStore(fileURL: url).settings
        #expect(settings.speechModel == .tinyasrEnRuUk)
        #expect(settings.language == .ru)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru", "en"])
    }

    @Test("a stored choice with codes the model no longer has keeps only the known ones, or the model's first two if none is left")
    func unknownStoredCodes() throws {
        let json = #"{"recognitionLanguages":{"tinyasr-en-ru-uk":["ru","xx"],"tinyasr-bg-sr-hr-bs-sl-mk":["zz"]}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru"])
        #expect(settings.languages(for: .tinyasrBgSrHrBsSlMk) == ["bg", "sr"])
    }

    @Test("a damaged recognition-languages value never blocks startup: the model's first two languages are used")
    func damagedValue() throws {
        let json = #"{"recognitionLanguages":"oops","soundTheme":"soft"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.soundTheme == .soft)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
    }

    @Test("the checked languages go to tinyasr comma-separated, and live recognition starts from the first of them")
    func libraryArguments() {
        let args = TinyASRLanguages.arguments(["en", "ru"])
        #expect(args.langs == "en,ru")
        #expect(args.startLang == "en")
        let russianOnly = TinyASRLanguages.arguments(["ru"])
        #expect(russianOnly.langs == "ru")
        #expect(russianOnly.startLang == "ru")
    }

    @Test("with no languages given (a model without the option), tinyasr gets no language limit")
    func noArguments() {
        let args = TinyASRLanguages.arguments([])
        #expect(args.langs == nil)
        #expect(args.startLang == nil)
    }
}
