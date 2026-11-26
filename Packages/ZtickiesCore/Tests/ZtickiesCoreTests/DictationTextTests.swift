import Testing
@testable import ZtickiesCore

/// The words of one dictation: confirmed segments joined with one space, and the provisional words after them.
@Suite struct DictationTextTests {
    @Test func dictatedSingleLineFieldsKeepWordsAndPunctuationWithoutLineBreaks() {
        #expect(DictationText.singleLine("  Ward  7.\n\nMonday\tclinic  ") == "Ward 7. Monday clinic")
        #expect(DictationText.singleLine("\n\t") == "")
    }

    @Test func provisionalWordsReplaceEachOther() {
        var t = DictationText()
        t.receive("buy", final: false)
        t.receive("buy milk", final: false)
        #expect(t.shown == "buy milk")
        #expect(t.confirmed == "")
    }

    @Test func aPassWithoutWordsDoesNotBlankLiveText() {
        var text = DictationText()
        text.receive("buy milk", final: false)
        text.receive("", final: false)
        #expect(text.shown == "buy milk")
        text.receive("buy milk and eggs", final: false)
        #expect(text.shown == "buy milk and eggs")
    }

    @Test func aSuccessfulEmptyLastPassCanRetractAnEarlierGuess() {
        var text = DictationText()
        text.receive("buy", final: false)
        text.receive("", final: false)
        #expect(text.result(keepProvisional: true) == "buy") // The fallback if recognition is interrupted.
        text.replaceAll(with: "")
        #expect(text.result(keepProvisional: true) == nil)
    }

    @Test func aFinalSegmentIsConfirmedAndClearsTheProvisionalWords() {
        var t = DictationText()
        t.receive("buy milk", final: false)
        t.receive("Buy milk.", final: true)
        #expect(t.confirmed == "Buy milk.")
        #expect(t.provisional == "")
        t.receive("and eggs", final: false)
        #expect(t.shown == "Buy milk. and eggs")
    }

    /// The slip draws confirmed and provisional words in two inks, with the join's own gap between them.
    @Test func theGapBetweenConfirmedAndProvisionalWordsFollowsTheJoin() {
        #expect(DictationText.separator(between: "Buy milk.", and: "and eggs") == " ")
        #expect(DictationText.separator(between: "Buy milk", and: ".") == "")
        #expect(DictationText.separator(between: "", and: "buy") == "")
        #expect(DictationText.separator(between: "buy", and: "") == "")
        var t = DictationText()
        t.receive("Buy milk.", final: true)
        t.receive("and eggs", final: false)
        #expect(t.confirmed + DictationText.separator(between: t.confirmed, and: t.provisional) + t.provisional == t.shown)
    }

    @Test func finalSegmentsAreJoinedWithOneSpace() {
        var t = DictationText()
        t.receive("Buy milk.", final: true)
        t.receive("And eggs.", final: true)
        #expect(t.confirmed == "Buy milk. And eggs.")
    }

    @Test func noSpaceBeforePunctuation() {
        var t = DictationText()
        t.receive("Buy milk", final: true)
        t.receive(".", final: true)
        #expect(t.confirmed == "Buy milk.")
    }

    @Test func theResultKeepsOrDropsTheProvisionalWords() {
        var t = DictationText()
        t.receive("Buy milk.", final: true)
        t.receive("and eggs", final: false)
        #expect(t.result(keepProvisional: true) == "Buy milk. and eggs")
        #expect(t.result(keepProvisional: false) == "Buy milk.")
    }

    @Test func emptyOrBlankWordsGiveNoResult() {
        for blank in ["", "  ", "\n"] {
            var final = DictationText()
            final.receive(blank, final: true)
            #expect(final.result(keepProvisional: true) == nil)
            var provisional = DictationText()
            provisional.receive(blank, final: false)
            #expect(provisional.result(keepProvisional: true) == nil)
        }
        #expect(DictationText().result(keepProvisional: true) == nil)
    }
}

@Test func parakeetComesFirstThenUltraThenApple() {
    #expect(SpeechEngineKind.allCases == [.parakeetV2, .parakeetUltra, .apple])
    #expect(SpeechEngineKind.parakeetV2.rawValue == "parakeetV2")
    #expect(SpeechEngineKind.parakeetUltra.rawValue == "parakeetUltra")
    #expect(SpeechEngineKind.apple.rawValue == "apple")
}
