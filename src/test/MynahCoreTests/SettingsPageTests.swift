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
}
