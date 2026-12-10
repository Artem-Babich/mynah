// SPDX-License-Identifier: GPL-3.0-or-later
// User story: the tinyasr en-ru-uk model keeps hearing my Russian as Ukrainian. In Settings → General,
// under the speech model, I see «Recognition languages» with a checkbox for each language of the chosen
// tinyasr model and uncheck the ones I never speak. Mynah then recognises only in the checked languages,
// both in the live bar and in the pasted text, from the next dictation on — no restart. Each model keeps
// its own choice, so switching models back and forth loses nothing. Untouched settings (and older
// settings files) keep every language of the model, as before. At least one language always stays checked.
// Parakeet v3 has no language option, so it shows no checkboxes. (R3, R57)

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

    @Test("when I never touched the checkboxes, every language of the model is checked (the old behaviour)")
    func defaultAllLanguages() {
        let settings = AppSettings()
        for model in SpeechModel.allCases {
            #expect(settings.languages(for: model) == model.languages)
        }
    }

    @Test("a settings file from before recognition languages existed opens without errors, with every language checked")
    func olderFileAllLanguages() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"speechModel":"tinyasr-en-ru-uk","language":"ru"}"#.utf8).write(to: url)
        let settings = SettingsStore(fileURL: url).settings
        #expect(settings.speechModel == .tinyasrEnRuUk)
        #expect(settings.language == .ru)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru", "uk"])
    }

    @Test("unchecking Ukrainian leaves English and Russian, and the choice survives a restart")
    func uncheckSurvivesRestart() throws {
        let url = tempFile()
        var settings = AppSettings()
        settings.speechModel = .tinyasrEnRuUk
        settings.setLanguage("uk", enabled: false, for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
        try SettingsStore(fileURL: url).update(settings)
        #expect(SettingsStore(fileURL: url).settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
    }

    @Test("each model keeps its own choice: switching to another model and back loses nothing")
    func perModelChoice() {
        var settings = AppSettings()
        settings.speechModel = .tinyasrEnRuUk
        settings.setLanguage("uk", enabled: false, for: .tinyasrEnRuUk)
        settings.speechModel = .tinyasrBgSrHrBsSlMk
        settings.setLanguage("mk", enabled: false, for: .tinyasrBgSrHrBsSlMk)
        settings.speechModel = .parakeetV3
        settings.speechModel = .tinyasrEnRuUk
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
        #expect(settings.languages(for: .tinyasrBgSrHrBsSlMk) == ["bg", "sr", "sr_latn", "hr", "bs", "sl"])
    }

    @Test("the last checked language cannot be unchecked")
    func lastLanguageStays() {
        var settings = AppSettings()
        settings.setLanguage("en", enabled: false, for: .tinyasrEnRuUk)
        settings.setLanguage("uk", enabled: false, for: .tinyasrEnRuUk)
        settings.setLanguage("ru", enabled: false, for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru"])
    }

    @Test("checking a language again adds it back in the model's order, whatever order I clicked in")
    func recheckKeepsModelOrder() {
        var settings = AppSettings()
        settings.setLanguage("en", enabled: false, for: .tinyasrEnRuUk)
        settings.setLanguage("uk", enabled: false, for: .tinyasrEnRuUk)
        settings.setLanguage("uk", enabled: true, for: .tinyasrEnRuUk)
        settings.setLanguage("en", enabled: true, for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru", "uk"])
    }

    @Test("a language the model does not have cannot be checked")
    func foreignLanguageIgnored() {
        var settings = AppSettings()
        settings.setLanguage("uk", enabled: false, for: .tinyasrEnRuUk)
        settings.setLanguage("de", enabled: true, for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
    }

    @Test("a stored choice with codes the model no longer has keeps only the known ones, or every language if none is left")
    func unknownStoredCodes() throws {
        let json = #"{"recognitionLanguages":{"tinyasr-en-ru-uk":["ru","xx"],"tinyasr-bg-sr-hr-bs-sl-mk":["zz"]}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru"])
        #expect(settings.languages(for: .tinyasrBgSrHrBsSlMk) == SpeechModel.tinyasrBgSrHrBsSlMk.languages)
    }

    @Test("a damaged recognition-languages value never blocks startup: every language is checked")
    func damagedValue() throws {
        let json = #"{"recognitionLanguages":"oops","soundTheme":"soft"}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.soundTheme == .soft)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru", "uk"])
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
