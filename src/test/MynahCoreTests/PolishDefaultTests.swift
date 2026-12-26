// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.3, R42/R58; 0.7.4: no switch, no «Skip», an item of its own): polish is on from the start.
// On a fresh install the Welcome window shows two downloads: the speech model first (I can dictate as soon as
// it is ready) and right after it the «Text polish model» item. Until the polish model is ready the text is
// pasted unpolished. If its download fails, the item says why and offers «Retry»; nothing else is blocked. If
// my disk is almost full, the item says so and does not start. Settings → General shows the same progress,
// error and «Retry». On Intel Macs there is no polish item.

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
    // 0.7.4: polish has no switch, so the 0.7.3 migration of an old «off» is gone (PolishMandatoryTests.noSwitch).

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
        #expect(noSpace.detail(.en) == "Not enough disk space: needs 4.0 GB free, 1.2 GB available. Free up space and click Retry.")
        #expect(noSpace.detail(.ru) == "Мало места на диске: нужно 4,0 ГБ свободных, есть 1,2 ГБ. Освободите место и нажмите «Повторить».")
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

    @Test("the polish item shows download progress")
    func downloadingRow() {
        let s = checklist(.downloading(0.4))
        #expect(s.polishStep == .inProgress(0.4))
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
        #expect(s.canTry)
    }

    @Test("a ready polish model shows ✅")
    func readyRow() {
        let s = checklist(.ready)
        #expect(s.polishStep == .done)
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

}
