// SPDX-License-Identifier: GPL-3.0-or-later
// User story (0.7.9, replaces the 0.7.4 order Home, Shortcuts, Vocabulary, Sound, General): the Settings sidebar
// lists the pages in this order: Home, General, Shortcuts, Sound, Vocabulary.

import Testing
@testable import MynahCore

@Suite("Settings pages")
struct SettingsPageTests {
    @Test("the sidebar order is Home, General, Shortcuts, Sound, Vocabulary (Главная, Общие, Горячие клавиши, Звук, Словарь)")
    func order() {
        #expect(SettingsPage.allCases.map { $0.title(.en) } == ["Home", "General", "Shortcuts", "Sound", "Vocabulary"])
        #expect(SettingsPage.allCases.map { $0.title(.ru) } == ["Главная", "Общие", "Горячие клавиши", "Звук", "Словарь"])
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
