// SPDX-License-Identifier: GPL-3.0-or-later
// User story: I dictate almost only in Russian, with English terms in it («нажми Option W»), on the tinyasr en-ru-uk
// model with English and Russian on. Since dictations are recognized in short pieces (0.7.4), a short Russian piece
// kept coming out as English gibberish («Nasvania company in the Bishop Rost»), because the library tried both
// languages on it and took the one it was surer of. Now Settings → General has «Primary language» and «Second
// language» (the second may be «None»): every piece is recognized in my primary language, which keeps the English
// terms I say in it. The second language is tried only when the primary heard (almost) no words — the single-language
// recognizer hears nothing in speech of another language — and wins only when it heard more. My settings from 0.8.1
// (English + Russian checked, English interface, history in Cyrillic) become: primary Russian, second English.
// Parakeet v3 has no language option. (R3, R57, R61)

import Foundation
import Testing
@testable import MynahCore

/// Records which languages a piece was recognized in and answers from a table.
private actor FakeRecognizer {
    private let answers: [String: String]
    private(set) var asked: [String] = []
    init(_ answers: [String: String]) { self.answers = answers }
    func recognize(_ code: String) -> String {
        asked.append(code)
        return answers[code] ?? ""
    }
}

@Suite("Primary and second recognition language (R61)")
struct PrimaryLanguageTests {
    // MARK: recognition

    @Test("a piece is recognized in the primary language only when it heard words: the second language is not even tried")
    func primaryHeardWords() async throws {
        let fake = FakeRecognizer(["ru": "Название компании, напиши, пожалуйста.", "en": "Nasvania company in the Bishop Rost."])
        let text = try await PrimaryLanguage.recognize(seconds: 2.5, primary: "ru", secondary: "en") { await fake.recognize($0) }
        #expect(text == "Название компании, напиши, пожалуйста.")
        #expect(await fake.asked == ["ru"])
    }

    @Test("English terms said inside Russian stay as the primary language recognized them")
    func termsInsidePrimary() async throws {
        let fake = FakeRecognizer(["ru": "Нажми Option W и посмотри.", "en": "Nazhmi option W i posmotri."])
        let text = try await PrimaryLanguage.recognize(seconds: 2.6, primary: "ru", secondary: "en") { await fake.recognize($0) }
        #expect(text == "Нажми Option W и посмотри.")
        #expect(await fake.asked == ["ru"])
    }

    @Test("when the primary language heard nothing, the second language is tried and its words are pasted")
    func secondaryWhenPrimaryHeardNothing() async throws {
        let fake = FakeRecognizer(["ru": "", "en": "Sounds good."])
        let text = try await PrimaryLanguage.recognize(seconds: 1.2, primary: "ru", secondary: "en") { await fake.recognize($0) }
        #expect(text == "Sounds good.")
        #expect(await fake.asked == ["ru", "en"])
    }

    @Test("when the primary language heard only a stray word in long speech, the second language wins if it heard more")
    func secondaryWhenPrimarySparse() async throws {
        let english = "Please send me the latest version of the report before the meeting tomorrow."
        let fake = FakeRecognizer(["ru": "Плиз.", "en": english])
        let text = try await PrimaryLanguage.recognize(seconds: 6, primary: "ru", secondary: "en") { await fake.recognize($0) }
        #expect(text == english)
    }

    @Test("a short word in a short piece is enough for the primary language: the second is not tried")
    func oneWordShortPiece() async throws {
        let fake = FakeRecognizer(["ru": "Да.", "en": "Yeah, yeah."])
        let text = try await PrimaryLanguage.recognize(seconds: 1.5, primary: "ru", secondary: "en") { await fake.recognize($0) }
        #expect(text == "Да.")
        #expect(await fake.asked == ["ru"])
    }

    @Test("when the second language heard no more words than the primary, the primary text stays (silence, noise)")
    func primaryKeptWhenSecondHeardNoMore() async throws {
        let silent = FakeRecognizer([:])
        #expect(try await PrimaryLanguage.recognize(seconds: 10, primary: "ru", secondary: "en") { await silent.recognize($0) } == "")
        let quiet = FakeRecognizer(["ru": "Ну.", "en": "No."])
        #expect(try await PrimaryLanguage.recognize(seconds: 10, primary: "ru", secondary: "en") { await quiet.recognize($0) } == "Ну.")
    }

    @Test("without a second language only the primary language is used, even when it heard nothing")
    func noSecondLanguage() async throws {
        let fake = FakeRecognizer(["ru": "", "en": "Sounds good."])
        let text = try await PrimaryLanguage.recognize(seconds: 1.2, primary: "ru", secondary: nil) { await fake.recognize($0) }
        #expect(text == "")
        #expect(await fake.asked == ["ru"])
    }

    @Test("the live bar recognizes in the primary language only")
    func liveBarPrimaryOnly() {
        let args = TinyASRLanguages.liveArguments(["ru", "en"])
        #expect(args.langs == "ru")
        #expect(args.startLang == "ru")
        let none = TinyASRLanguages.liveArguments([])
        #expect(none.langs == nil)
        #expect(none.startLang == nil)
    }

    // MARK: settings

    @Test("I choose the primary and the second language; the second may be none; both survive a restart")
    func chooseBothSurvivesRestart() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mynah-roles-\(UUID().uuidString)").appendingPathComponent("settings.json")
        var settings = AppSettings()
        settings.setPrimaryLanguage("uk", for: .tinyasrEnRuUk)
        settings.setSecondaryLanguage("ru", for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["uk", "ru"])
        try SettingsStore(fileURL: url).update(settings)
        #expect(SettingsStore(fileURL: url).settings.languages(for: .tinyasrEnRuUk) == ["uk", "ru"])
        settings.setSecondaryLanguage(nil, for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["uk"])
        #expect(settings.primaryLanguage(for: .tinyasrEnRuUk) == "uk")
        #expect(settings.secondaryLanguage(for: .tinyasrEnRuUk) == nil)
    }

    @Test("choosing the second language as primary swaps the two, so they never coincide")
    func primarySwapsWithSecond() {
        var settings = AppSettings()
        settings.setPrimaryLanguage("ru", for: .tinyasrEnRuUk)
        settings.setSecondaryLanguage("en", for: .tinyasrEnRuUk)
        settings.setPrimaryLanguage("en", for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
        settings.setSecondaryLanguage("en", for: .tinyasrEnRuUk)  // the primary itself: ignored
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
    }

    @Test("a language the model does not have can be chosen neither as primary nor as second")
    func foreignCodesIgnored() {
        var settings = AppSettings()
        settings.setPrimaryLanguage("ru", for: .tinyasrEnRuUk)
        settings.setSecondaryLanguage("en", for: .tinyasrEnRuUk)
        settings.setPrimaryLanguage("de", for: .tinyasrEnRuUk)
        settings.setSecondaryLanguage("de", for: .tinyasrEnRuUk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru", "en"])
    }

    @Test("each model keeps its own primary and second language")
    func perModelRoles() {
        var settings = AppSettings()
        settings.setPrimaryLanguage("ru", for: .tinyasrEnRuUk)
        settings.setSecondaryLanguage(nil, for: .tinyasrEnRuUk)
        settings.setPrimaryLanguage("sr_latn", for: .tinyasrBgSrHrBsSlMk)
        settings.setSecondaryLanguage("hr", for: .tinyasrBgSrHrBsSlMk)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru"])
        #expect(settings.languages(for: .tinyasrBgSrHrBsSlMk) == ["sr_latn", "hr"])
        #expect(settings.languages(for: .parakeetV3).isEmpty)
    }

    @Test("the pickers' labels and the «None» choice exist in English and Russian")
    func pickerTexts() {
        #expect(L.t(.primaryLanguage, .en) == "Primary language")
        #expect(L.t(.primaryLanguage, .ru) == "Основной язык")
        #expect(L.t(.secondaryLanguage, .en) == "Second language")
        #expect(L.t(.secondaryLanguage, .ru) == "Второй язык")
        #expect(L.t(.noSecondaryLanguage, .en) == "None")
        #expect(L.t(.noSecondaryLanguage, .ru) == "Нет")
    }

    // MARK: migration from the checkboxes (0.8.1 and older)

    @Test("my 0.8.1 settings (English + Russian checked, English interface, history mostly Cyrillic) become primary Russian, second English")
    func ownerMigration() throws {
        let json = #"{"language":"en","speechModel":"tinyasr-en-ru-uk","recognitionLanguages":{"tinyasr-en-ru-uk":["en","ru"]}}"#
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        let migrated = settings.migrateRecognitionLanguages(historyMostlyCyrillic: true)
        #expect(migrated)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru", "en"])
    }

    @Test("with Russian checked and a Russian interface, Russian becomes primary even with no history")
    func russianInterfaceMigration() throws {
        let json = #"{"language":"ru","recognitionLanguages":{"tinyasr-en-ru-uk":["en","ru"]}}"#
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        settings.migrateRecognitionLanguages(historyMostlyCyrillic: false)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["ru", "en"])
    }

    @Test("otherwise the first checked language becomes primary and the next checked one second")
    func firstCheckedMigration() throws {
        let json = #"{"language":"en","recognitionLanguages":{"tinyasr-en-ru-uk":["en","ru"],"tinyasr-bg-sr-hr-bs-sl-mk":["sr","hr","mk"]}}"#
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        settings.migrateRecognitionLanguages(historyMostlyCyrillic: false)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
        #expect(settings.languages(for: .tinyasrBgSrHrBsSlMk) == ["sr", "hr"])
    }

    @Test("Russian not checked is never made primary, whatever the interface and history; one checked language has no second")
    func russianUncheckedMigration() throws {
        let json = #"{"language":"ru","recognitionLanguages":{"tinyasr-en-ru-uk":["en","uk"],"tinyasr-bg-sr-hr-bs-sl-mk":["mk"]}}"#
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        settings.migrateRecognitionLanguages(historyMostlyCyrillic: true)
        #expect(settings.languages(for: .tinyasrEnRuUk) == ["en", "uk"])
        #expect(settings.languages(for: .tinyasrBgSrHrBsSlMk) == ["mk"])
    }

    @Test("the migration runs once: a later change of the interface language does not reorder my languages")
    func migrationOnce() throws {
        let json = #"{"language":"en","recognitionLanguages":{"tinyasr-en-ru-uk":["en","ru"]}}"#
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        let migrated = settings.migrateRecognitionLanguages(historyMostlyCyrillic: false)
        #expect(migrated)
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        var restarted = saved
        restarted.language = .ru
        let again = restarted.migrateRecognitionLanguages(historyMostlyCyrillic: true)
        #expect(!again)
        #expect(restarted.languages(for: .tinyasrEnRuUk) == ["en", "ru"])
    }

    @Test("a history is «mostly Cyrillic» when its Cyrillic letters outnumber its Latin ones")
    func cyrillicHistory() {
        #expect(RecognitionLanguageMigration.mostlyCyrillic(["Нажми Option W и посмотри, что там.", "Sounds good."]))
        #expect(!RecognitionLanguageMigration.mostlyCyrillic(["Please send the report.", "Да."]))
        #expect(!RecognitionLanguageMigration.mostlyCyrillic([]))
    }
}
