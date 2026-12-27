// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.8, R47): the speech model is chosen only in Settings → General (no submenu in the menu-bar menu any
// more), so General also shows how the chosen model is doing. While it downloads or loads, a line under the picker
// says «Loading model… 42%»; when the download failed, it says why, in orange, with «Retry». When the model is ready,
// nothing is shown under the picker. Same words as the menu status and the Welcome checklist.

import Testing
@testable import MynahCore

@Suite("Settings → General: the speech model's status (0.7.8)")
struct SpeechModelStatusTests {
    @Test("a ready model shows no status line and no «Retry»")
    func ready() {
        #expect(ModelStatus.ready.settingsDetail(.en) == nil)
        #expect(!ModelStatus.ready.canRetry)
    }

    @Test("while the model loads, the line says «Loading model… 42%»; without a percentage, «Loading model…»")
    func loading() {
        #expect(ModelStatus.loading(0.42).settingsDetail(.en) == "Loading model… 42%")
        #expect(ModelStatus.loading(0.42).settingsDetail(.ru) == "Загрузка модели… 42%")
        #expect(ModelStatus.loading(0).settingsDetail(.en) == "Loading model…")
        #expect(ModelStatus.loading(1).settingsDetail(.en) == "Loading model…")
        #expect(!ModelStatus.loading(0.42).canRetry)
    }

    @Test("a failed download says why and offers «Retry»")
    func failed() {
        #expect(ModelStatus.failed("No internet").settingsDetail(.en) == "Download failed: No internet")
        #expect(ModelStatus.failed("Нет интернета").settingsDetail(.ru) == "Не удалось скачать: Нет интернета")
        #expect(ModelStatus.failed("No internet").canRetry)
    }
}
