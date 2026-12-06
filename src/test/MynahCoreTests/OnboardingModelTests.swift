// SPDX-License-Identifier: GPL-3.0-or-later
// User story: in the Welcome checklist, step 3 «Speech model» lets me pick the model right away —
// the same list as in the menu and Settings, each with its languages and download size. Parakeet
// starts downloading by default. If I pick another model, step 3 starts over for it: its hint and
// progress are about the model I picked, not the previous one. (R53)

import Testing
@testable import MynahCore

@Suite("Welcome checklist: choosing the speech model")
struct OnboardingModelTests {
    private func state(model: ModelStatus = .loading(0.3)) -> OnboardingChecklist {
        OnboardingChecklist(microphone: .granted, accessibility: true, model: model)
    }

    @Test("step 3 offers the same models as the menu and Settings, each labelled with its languages and download size")
    func choices() {
        #expect(OnboardingChecklist.modelChoices == SpeechModel.allCases)
        let label = SpeechModel.tinyasrEnRuUk.choiceLabel(.en)
        #expect(label.contains("Russian"))
        #expect(label.contains("35 MB"))
        #expect(SpeechModel.tinyasrEnRuUk.choiceLabel(.ru).contains("35 МБ"))
        #expect(SpeechModel.parakeetV3.choiceLabel(.en).contains("470 MB"))
        #expect(SpeechModel.tinyasrBgSrHrBsSlMk.choiceLabel(.en).contains("39 MB"))
    }

    @Test("by default step 3 downloads Parakeet, and its hint names Parakeet's size")
    func defaultParakeet() {
        let s = state()
        #expect(s.speechModel == .parakeetV3)
        #expect(s.modelHint(.en).contains("470"))
    }

    @Test("choosing another model starts step 3 over for it: progress from zero and that model's size in the hint")
    func chooseAnother() {
        var s = state(model: .ready)
        s.choose(.tinyasrEnRuUk)
        #expect(s.speechModel == .tinyasrEnRuUk)
        #expect(s.modelStep == .inProgress(0))
        #expect(s.modelHint(.en).contains("35"))
        #expect(s.modelHint(.ru).contains("35"))
        #expect(!s.canTry)
    }

    @Test("choosing the model that is already selected changes nothing")
    func chooseSame() {
        var s = state(model: .ready)
        s.choose(.parakeetV3)
        #expect(s.modelStep == .done)
        #expect(s.canTry)
    }

    @Test("when the download fails, the hint shows the reason instead of the size")
    func failedHint() {
        let s = state(model: .failed("HTTP 404"))
        #expect(s.modelHint(.en).contains("HTTP 404"))
        #expect(!s.modelHint(.en).contains("470"))
    }
}
