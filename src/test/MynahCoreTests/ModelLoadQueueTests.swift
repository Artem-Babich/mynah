// SPDX-License-Identifier: GPL-3.0-or-later
// User story: if I choose another speech model while the previous one is still downloading,
// that download stops right away instead of using my network and disk in the background, and
// only the model I chose last is loaded. (R49)

import Testing
@testable import MynahCore

@Suite("Speech models: download in progress when another model is chosen")
@MainActor
struct ModelLoadQueueTests {
    @Test("choosing another model while one is still downloading cancels the old download")
    func cancelsRunningLoad() async {
        let loads = ModelLoadQueue()
        let old = loads.start { try? await Task.sleep(nanoseconds: 30_000_000_000) }
        let new = loads.start {}
        await new.value
        #expect(old.isCancelled)
        old.cancel()  // never leave the 30 s sleep behind
    }

    @Test("a load with nothing else running is never cancelled and runs to the end")
    func singleLoadCompletes() async {
        let loads = ModelLoadQueue()
        let task = loads.start {}
        await task.value
        #expect(!task.isCancelled)
    }
}
