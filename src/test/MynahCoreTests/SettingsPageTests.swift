// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.4): the Settings sidebar lists the pages in the order I use them: Home, Shortcuts,
// Vocabulary, Sound, General.

import Testing
@testable import MynahCore

@Suite("Settings pages")
struct SettingsPageTests {
    @Test("the sidebar order is Home, Shortcuts, Vocabulary, Sound, General")
    func order() {
        #expect(SettingsPage.allCases.map { $0.title(.en) } == ["Home", "Shortcuts", "Vocabulary", "Sound", "General"])
    }

    // User story (0.7.7): the log and the history file left the menu-bar menu. I open them in Settings → General,
    // in one row of buttons: «Open log», «Open history (JSON)», «Open data folder».
    @Test("Settings → General has the buttons «Open log», «Open history (JSON)», «Open data folder», in this order")
    func generalFileButtons() {
        #expect(GeneralFileButton.allCases.map { $0.title(.en) } == ["Open log", "Open history (JSON)", "Open data folder"])
        #expect(GeneralFileButton.allCases.map { $0.title(.ru) }
                == ["Открыть лог", "Открыть историю (JSON)", "Открыть папку данных"])
    }
}
