// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.4, R42/R58): text polish is part of Mynah, not an option. There is no switch to turn it off,
// in Settings, the menu or the Welcome window (no «Skip»). On a Mac with Apple Silicon the polish model is a
// download of its own: the 4th item of the Welcome checklist, «Text polish model», with Done / progress / Retry.
// Until it is ready, dictation is pasted as recognized. If I had turned polish off in 0.7.x, it is on after the
// update and the model downloads in the background. On Intel Macs there is no polish at all.
// Settings → General shows only what can be set: the instruction (field, «Reset to default», «Copy setup
// prompt»), plus the model's status while it is not ready. No description paragraph, no «Allow style changes»:
// with the built-in instruction only light corrections pass; once I write my own instruction, the style may
// change. The setup prompt is in Russian when the interface is Russian or the speech model hears Russian.

import Foundation
import Testing
@testable import MynahCore

@Suite("Text polish is always on (0.7.4)")
struct PolishMandatoryTests {
    private func open(_ json: String) throws -> AppSettings {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mynah-mandatory-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: url)
        return SettingsStore(fileURL: url).settings
    }

    private func saved(_ settings: AppSettings) throws -> String {
        String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
    }

    @Test("there is no polish on/off setting: a 0.7.x file with polish off opens without it and it is no longer saved")
    func noSwitch() throws {
        let s = try open(#"{"textPolish":false,"polishOnByDefault":true,"language":"ru"}"#)
        #expect(s.language == .ru)
        let json = try saved(s)
        #expect(!json.contains("textPolish"))
        #expect(!json.contains("polishOnByDefault"))
    }

    @Test("with the built-in instruction only light corrections pass; with my own instruction the style may change")
    func styleFollowsInstruction() {
        var s = AppSettings()
        #expect(s.polishStyle.allowStyleChanges == false)
        s.setPolishInstruction(PolishPrompt.defaultInstruction)
        #expect(s.polishStyle.allowStyleChanges == false)
        s.setPolishInstruction("   ")
        #expect(s.polishStyle.allowStyleChanges == false)
        s.setPolishInstruction("Write formally.")
        #expect(s.polishStyle == PolishStyle(instruction: "Write formally.", allowStyleChanges: true))
        s.resetPolishInstruction()
        #expect(s.polishStyle.allowStyleChanges == false)
    }

    @Test("an old «Allow style changes» setting is ignored and no longer saved")
    func oldStyleSwitchIgnored() throws {
        let s = try open(#"{"polishAllowStyleChanges":true}"#)
        #expect(s.polishStyle.allowStyleChanges == false)
        #expect(!(try saved(s)).contains("polishAllowStyleChanges"))
    }

    @Test("the setup prompt is in Russian when the interface is Russian or the speech model hears Russian")
    func setupPromptLanguage() {
        func isRussian(_ language: AppLanguage, _ model: SpeechModel) -> Bool {
            var s = AppSettings()
            s.language = language
            s.speechModel = model
            return PolishSetupPrompt.text(for: s).contains("Помоги мне")
        }
        #expect(isRussian(.en, .parakeetV3))  // Parakeet v3 hears Russian among its 25 languages
        #expect(isRussian(.en, .tinyasrEnRuUk))
        #expect(!isRussian(.en, .tinyasrBgSrHrBsSlMk))
        #expect(isRussian(.ru, .tinyasrBgSrHrBsSlMk))
    }

    @Test("the setup prompt explains the built-in and own instruction without the removed switch", arguments: AppLanguage.allCases)
    func setupPromptNoSwitch(language: AppLanguage) {
        var s = AppSettings()
        s.language = language
        s.speechModel = language == .en ? .tinyasrBgSrHrBsSlMk : .parakeetV3
        let text = PolishSetupPrompt.text(for: s)
        #expect(!text.contains("Allow style changes") && !text.contains("Разрешить менять стиль"))
        #expect(text.contains(language == .en ? "my own instruction" : "своей инструкцией"))
    }

    // MARK: Welcome, 4th item

    private func checklist(_ polish: PolishState, speech: ModelStatus = .ready) -> OnboardingChecklist {
        OnboardingChecklist(microphone: .granted, accessibility: true, model: speech, polish: polish)
    }

    @Test("the 4th Welcome item is «Text polish model», described like the speech model, with its size")
    func welcomeItem() {
        #expect(OnboardingChecklist.polishTitle(.en) == "Text polish model")
        #expect(OnboardingChecklist.polishTitle(.ru) == "Модель полировки текста")
        let s = checklist(.downloading(0.4))
        #expect(s.polishHint(.en) == "Fixes punctuation and misheard words before pasting. Downloads once (~2.5 GB).")
        #expect(s.polishHint(.ru) == "Исправляет пунктуацию и неверно распознанные слова перед вставкой. Скачивается один раз (~2,5 ГБ).")
        #expect(checklist(.ready).polishHint(.en) == s.polishHint(.en))
        #expect(s.polishStep == .inProgress(0.4))
    }

    @Test("while it waits for the speech model the item says so; an error or a full disk shows why, with «Retry»")
    func welcomeItemStates() {
        #expect(checklist(.waiting, speech: .loading(0.3)).polishHint(.en) == "Starts after the speech model")
        #expect(checklist(.failed("HTTP 500")).polishHint(.en).contains("HTTP 500"))
        #expect(checklist(.failed("HTTP 500")).polishStep == .failed("HTTP 500"))
        #expect(checklist(.noSpace(needed: 4_000_000_000, available: 1_000_000_000)).polishHint(.en).contains("disk space"))
    }

    @Test("a failed model says it could not be set up (not «model error»); preparing a downloaded model reads differently from downloading")
    func plainWording() {
        #expect(PolishState.failed("No internet connection").detail(.en) == "Couldn't set up the model: No internet connection")
        #expect(PolishState.failed("Нет подключения к интернету").detail(.ru) == "Не удалось подготовить модель: Нет подключения к интернету")
        #expect(PolishState.loading.detail(.ru) == "Подготовка модели…")
        #expect(PolishState.loading.detail(.ru) != PolishState.downloading(0).detail(.ru))
    }

    @Test("a failed speech model download in Welcome offers «Retry», like the polish item; not while loading or ready")
    func speechModelRetry() {
        #expect(checklist(.ready, speech: .failed("No internet connection")).modelCanRetry)
        #expect(!checklist(.ready, speech: .loading(0.3)).modelCanRetry)
        #expect(!checklist(.ready, speech: .ready).modelCanRetry)
    }

    // MARK: Settings → General

    @Test("Settings shows the polish model's status only while it is not ready; on Intel, nothing about polish")
    func settingsStatus() {
        #expect(PolishState.downloading(0.4).showsStatusInSettings)
        #expect(PolishState.waiting.showsStatusInSettings)
        #expect(PolishState.loading.showsStatusInSettings)
        #expect(PolishState.failed("x").showsStatusInSettings)
        #expect(PolishState.noSpace(needed: 2, available: 1).showsStatusInSettings)
        #expect(!PolishState.ready.showsStatusInSettings)
        #expect(!PolishState.unsupported.showsStatusInSettings)
    }
}
