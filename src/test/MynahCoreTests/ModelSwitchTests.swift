// SPDX-License-Identifier: GPL-3.0-or-later
// User story: when I choose another speech model, Mynah switches to it right away — unless I am in
// the middle of a dictation: then the current recording is finished with the model it started with,
// and the new choice takes effect right after. (R49)

import Testing
@testable import MynahCore

@Suite("Speech models: switching")
struct ModelSwitchTests {
    @Test("choosing another model while idle loads it right away")
    func idleSwitch() {
        var s = ModelSwitch()
        #expect(s.request(.tinyasrEnRuUk, active: .parakeetV3, busy: false) == .tinyasrEnRuUk)
        #expect(s.finished(active: .tinyasrEnRuUk) == nil)
    }

    @Test("choosing the model already in use does nothing")
    func sameModel() {
        var s = ModelSwitch()
        #expect(s.request(.parakeetV3, active: .parakeetV3, busy: false) == nil)
    }

    @Test("a choice made during a recording or transcription takes effect when the dictation is finished")
    func deferredWhileBusy() {
        var s = ModelSwitch()
        #expect(s.request(.tinyasrEnRuUk, active: .parakeetV3, busy: true) == nil)
        #expect(s.finished(active: .parakeetV3) == .tinyasrEnRuUk)
        #expect(s.finished(active: .tinyasrEnRuUk) == nil)
    }

    @Test("only the last choice made during a dictation is applied")
    func lastChoiceWins() {
        var s = ModelSwitch()
        _ = s.request(.tinyasrEnRuUk, active: .parakeetV3, busy: true)
        _ = s.request(.tinyasrBgSrHrBsSlMk, active: .parakeetV3, busy: true)
        #expect(s.finished(active: .parakeetV3) == .tinyasrBgSrHrBsSlMk)
    }

    @Test("choosing the current model again during a dictation cancels the pending switch")
    func backToActive() {
        var s = ModelSwitch()
        _ = s.request(.tinyasrEnRuUk, active: .parakeetV3, busy: true)
        _ = s.request(.parakeetV3, active: .parakeetV3, busy: true)
        #expect(s.finished(active: .parakeetV3) == nil)
    }
}
