// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.3, R42/R58): polish is on from the start. On a fresh install the Welcome window's
// step 3 shows two downloads: the speech model first (I can dictate as soon as it is ready) and right
// after it «Text polish model (2.5 GB)». Until the polish model is ready the text is pasted unpolished.
// If its download fails, the row says why and offers «Retry»; nothing else is blocked. If my disk is
// almost full, the row says so and does not start. «Skip» turns polish off and cancels the download in
// one click. Settings → General shows the same progress, error and «Retry».
// When I update from 0.7.0–0.7.2: if I had turned polish off myself, it stays off; if I never touched it,
// it is now on and the model downloads in the background (menu and Settings show progress), without
// showing the Welcome window again. On Intel Macs there is no polish row.

import Foundation
import Testing
@testable import MynahCore

@Suite("Text polish on by default (0.7.3)")
struct PolishDefaultTests {
    private func file(_ json: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mynah-polish-default-\(UUID().uuidString)")
            .appendingPathComponent("settings.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
        return url
    }

    // MARK: settings migration

    @Test("a settings file from 0.7.0–0.7.2 with polish off and no polish model on disk (switch never used) turns polish on")
    func oldDefaultOffBecomesOn() throws {
        var s = SettingsStore(fileURL: try file(#"{"textPolish":false,"soundTheme":"soft"}"#)).settings
        #expect(s.resolveOldPolishDefault(modelInstalled: false) == true)
        #expect(s.textPolish == true)
        #expect(s.soundTheme == .soft)
    }

    @Test("a settings file from 0.7.0–0.7.2 with polish off but the model on disk (it was on, then turned off) keeps polish off")
    func oldExplicitOffKept() throws {
        var s = SettingsStore(fileURL: try file(#"{"textPolish":false}"#)).settings
        #expect(s.resolveOldPolishDefault(modelInstalled: true) == true)
        #expect(s.textPolish == false)
    }

    @Test("an old file with polish on keeps it on")
    func oldOnKept() throws {
        var s = SettingsStore(fileURL: try file(#"{"textPolish":true}"#)).settings
        #expect(s.resolveOldPolishDefault(modelInstalled: false) == false)
        #expect(s.textPolish == true)
    }

    @Test("after 0.7.3 saved the settings once, polish turned off stays off on the next launch, model on disk or not")
    func newFileOffIsTheUsersChoice() throws {
        let url = try file(#"{"textPolish":false}"#)
        let store = SettingsStore(fileURL: url)
        var s = store.settings
        _ = s.resolveOldPolishDefault(modelInstalled: true)
        try store.update(s)
        var reopened = SettingsStore(fileURL: url).settings
        #expect(reopened.resolveOldPolishDefault(modelInstalled: false) == false)
        #expect(reopened.textPolish == false)
    }

    @Test("a fresh install needs no migration: polish is simply on")
    func freshInstall() {
        var s = AppSettings()
        #expect(s.resolveOldPolishDefault(modelInstalled: false) == false)
        #expect(s.textPolish == true)
    }

    // MARK: when the download starts

    @Test("an installed polish model loads right away, even while the speech model is still loading")
    func installedLoads() {
        #expect(PolishDownload.start(installed: true, speechModelSettled: false, freeBytes: 0) == .load)
    }

    @Test("a missing polish model waits until the speech model is ready (or failed), so dictation is available first")
    func waitsForSpeechModel() {
        #expect(PolishDownload.start(installed: false, speechModelSettled: false, freeBytes: 100_000_000_000)
            == .waitForSpeechModel)
        #expect(PolishDownload.start(installed: false, speechModelSettled: true, freeBytes: 100_000_000_000) == .download)
    }

    @Test("with less free disk space than the model plus 1.5 GB to spare (~4.0 GB) the download does not start")
    func noSpace() {
        let needed = PolishDownload.requiredFreeBytes
        #expect(needed == Int64(PolishModel.file.compressedBytes) + 1_500_000_000)
        #expect(PolishDownload.start(installed: false, speechModelSettled: true, freeBytes: needed - 1)
            == .noSpace(needed: needed, available: needed - 1))
        #expect(PolishDownload.start(installed: false, speechModelSettled: true, freeBytes: needed) == .download)
    }

    @Test("when the free space cannot be read, the download starts anyway")
    func unknownSpace() {
        #expect(PolishDownload.start(installed: false, speechModelSettled: true, freeBytes: nil) == .download)
    }

    // MARK: states shown in Welcome, Settings and the menu

    @Test("waiting and no-space states explain themselves in both languages; no-space shows sizes in GB")
    func details() {
        #expect(PolishState.waiting.detail(.en) == "Starts after the speech model")
        #expect(PolishState.waiting.detail(.ru) == "Начнётся после модели распознавания")
        let noSpace = PolishState.noSpace(needed: 3_997_281_120, available: 1_230_000_000)
        #expect(noSpace.detail(.en) == "Not enough disk space: needs 4.0 GB free, 1.2 GB available")
        #expect(noSpace.detail(.ru) == "Мало места на диске: нужно 4,0 ГБ свободных, есть 1,2 ГБ")
    }

    @Test("«Retry» is offered after a failed download or a full disk, not while downloading or ready")
    func retry() {
        #expect(PolishState.failed("HTTP 500").canRetry)
        #expect(PolishState.noSpace(needed: 2, available: 1).canRetry)
        #expect(!PolishState.downloading(0.5).canRetry)
        #expect(!PolishState.ready.canRetry)
        #expect(!PolishState.off.canRetry)
        #expect(L.t(.polishRetry, .en) == "Retry")
        #expect(L.t(.polishRetry, .ru) == "Повторить")
    }

    // MARK: Welcome step 3

    private func checklist(_ polish: PolishState, speech: ModelStatus = .ready) -> OnboardingChecklist {
        OnboardingChecklist(microphone: .granted, accessibility: true, model: speech, polish: polish)
    }

    @Test("step 3 has a «Text polish model (2.5 GB)» row under the speech model")
    func polishRowTitle() {
        #expect(OnboardingChecklist.polishTitle(.en) == "Text polish model (2.5 GB)")
        #expect(OnboardingChecklist.polishTitle(.ru) == "Модель полировки текста (2,5 ГБ)")
    }

    @Test("the polish row shows download progress and can be skipped while downloading")
    func downloadingRow() {
        let s = checklist(.downloading(0.4))
        #expect(s.polishStep == .inProgress(0.4))
        #expect(s.polishCanSkip)
        #expect(s.polishHint(.en) == "Until it is ready, text is pasted without polish.")
    }

    @Test("dictation can be tried as soon as the speech model is ready, while the polish model is still downloading")
    func tryWhilePolishDownloads() {
        #expect(checklist(.downloading(0.1)).canTry)
        #expect(checklist(.failed("HTTP 500")).canTry)
    }

    @Test("a failed polish download shows the error and «Retry», and blocks nothing")
    func failedRow() {
        let s = checklist(.failed("HTTP 500"))
        #expect(s.polishStep == .failed("HTTP 500"))
        #expect(s.polishHint(.en).contains("HTTP 500"))
        #expect(s.polishCanSkip)
        #expect(s.canTry)
    }

    @Test("a ready polish model shows ✅ and no «Skip»")
    func readyRow() {
        let s = checklist(.ready)
        #expect(s.polishStep == .done)
        #expect(!s.polishCanSkip)
    }

    @Test("after «Skip» the row says polish is off and where to turn it on")
    func skippedRow() {
        let s = checklist(.off)
        #expect(s.polishStep == .active)
        #expect(!s.polishCanSkip)
        #expect(s.polishHint(.en) == "Off. You can turn it on in Settings → General.")
        #expect(s.polishHint(.ru) == "Выключена. Включить можно в Настройках → Общие.")
        #expect(L.t(.polishSkip, .en) == "Skip")
        #expect(L.t(.polishSkip, .ru) == "Не нужна")
    }

    @Test("on an Intel Mac there is no polish row")
    func intelNoRow() {
        #expect(checklist(.unsupported).polishStep == nil)
    }

    @Test("a download that fails for lack of internet says so in the interface language, other errors keep their text")
    func offlineMessage() {
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(L.downloadError(offline, .en) == "No internet connection")
        #expect(L.downloadError(offline, .ru) == "Нет подключения к интернету")
        let lost = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
        #expect(L.downloadError(lost, .ru) == "Нет подключения к интернету")
        let other = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "HTTP 500"])
        #expect(L.downloadError(other, .en) == "HTTP 500")
    }

    @Test("Settings → General names the polish model size the same way as Welcome (2.5 GB)")
    func sameSizeInSettings() {
        #expect(L.f(.textPolishHint, .en, L.gigabytes(Int64(PolishModel.file.compressedBytes), .en)).contains("2.5 GB"))
        #expect(L.f(.textPolishHint, .ru, L.gigabytes(Int64(PolishModel.file.compressedBytes), .ru)).contains("2,5 ГБ"))
    }
}
