// SPDX-License-Identifier: GPL-3.0-or-later
// User story: with a tinyasr model, the live bar shows what I am saying while I speak — words the
// model is sure about, followed by the words it may still correct. When I stop, the pasted text is
// the model's full second pass over the whole recording, word by word in order. (R21, R50)

import Foundation
import Testing
@testable import MynahCore

@Suite("tinyasr: live preview and final text")
struct TinyASRTextTests {
    @Test("the live preview shows the final words followed by the words that are not final yet")
    func finalThenPartial() {
        var live = TinyASRLiveText()
        live.apply(#"[{"type":"commit","words":[{"text":"Привет!","start":0.0,"end":0.2}]},"#
            + #"{"type":"partial","open":[{"text":"Сегодня","start":0.7,"end":1.1}],"tail":[{"text":"я","start":1.1,"end":1.2}]}]"#)
        #expect(live.text == "Привет! Сегодня я")
    }

    @Test("each partial replaces the previous one, while final words accumulate")
    func partialReplaced() {
        var live = TinyASRLiveText()
        live.apply(#"[{"type":"partial","open":[{"text":"Привіт","start":0,"end":0.2}],"tail":[]}]"#)
        #expect(live.text == "Привіт")
        live.apply(#"[{"type":"commit","words":[{"text":"Привет!","start":0,"end":0.2}]},{"type":"partial","open":[],"tail":[]}]"#)
        #expect(live.text == "Привет!")
        live.apply(#"[{"type":"commit","words":[{"text":"Как","start":1,"end":1.2},{"text":"дела?","start":1.2,"end":1.5}]}]"#)
        live.apply(#"[{"type":"partial","open":[{"text":"Хорошо","start":2,"end":2.4}],"tail":[]}]"#)
        #expect(live.text == "Привет! Как дела? Хорошо")
    }

    @Test("language switches and end-of-turn events do not change the text")
    func otherEvents() {
        var live = TinyASRLiveText()
        live.apply(#"[{"type":"commit","words":[{"text":"Да.","start":0,"end":0.2}]}]"#)
        live.apply(#"[{"type":"language","lang":"uk"},{"type":"eou","at":3.1,"p":0.93}]"#)
        #expect(live.text == "Да.")
    }

    @Test("output the preview cannot read is ignored and the previous text stays")
    func garbage() {
        var live = TinyASRLiveText()
        live.apply(#"[{"type":"commit","words":[{"text":"Да.","start":0,"end":0.2}]}]"#)
        live.apply("{{not json")
        live.apply("")
        #expect(live.text == "Да.")
    }

    @Test("the final text joins the words of every piece of the full pass in order, with single spaces")
    func finalText() {
        let pieces = [
            #"[{"text":"Сегодня","start":0.72,"end":1.12},{"text":"я","start":1.12,"end":1.28}]"#,
            #"[{"text":"проверяю","start":1.28,"end":1.84},{"text":"распознавание.","start":1.84,"end":2.28}]"#,
            "[]",
        ]
        #expect(TinyASRFileText.join(pieces) == "Сегодня я проверяю распознавание.")
        #expect(TinyASRFileText.join([]) == "")
    }
}
