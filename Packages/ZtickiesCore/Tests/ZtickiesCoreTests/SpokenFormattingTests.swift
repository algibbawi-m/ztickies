import Foundation
import Testing
@testable import ZtickiesCore

struct SpokenFormattingTests {
    @Test(arguments: [
        ("First tropony is negative, second, the ekg is normal.", "1. Tropony is negative\n2. The ekg is normal"),
        ("First call Sam. Second, book the room. New line done", "1. Call Sam\n2. Book the room\nDone"),
        ("First line therapy is a beta blocker, second line is amiodarone.", nil),
        ("First degree AV block. Second, the QT is long.", nil),
        ("First we stopped the heparin.", nil),
        ("First we called, second we wrote.", nil),
        ("First we called second, we wrote.", nil),
        ("First we called. Third, we wrote.", nil)
    ] as [(String, String?)])
    func implicitListWithAnUnpunctuatedFirst(input: String, formatted: String?) {
        let expected = formatted ?? input
        #expect(saved(input) == expected)
        let split = input.firstIndex(of: " ")!
        let live = SpokenFormatting.live(confirmed: String(input[..<split]), provisional: String(input[input.index(after: split)...]))
        #expect(live.confirmed + DictationText.separator(between: live.confirmed, and: live.provisional) + live.provisional == expected)
    }

    private func saved(_ words: String) -> String? {
        var transcript = DictationText()
        transcript.replaceAll(with: words)
        return transcript.result(keepProvisional: true)
    }

    @Test(arguments: [
        ("Call Sam full stop new paragraph bring twelve, not twenty.", "Call Sam.\n\nBring twelve, not twenty."),
        ("Call Sam. Full stop. New paragraph, bring twelve, not twenty.", "Call Sam.\n\nBring twelve, not twenty."),
        ("Full stop.", "."),
        ("Check the label full stop .5 milligrams", "Check the label. .5 milligrams"),
        ("Take notes new paragraph .5 milligrams", "Take notes\n\n.5 milligrams"),
        ("Make a list, first .5 milligrams second 12, not 20", "1. .5 milligrams\n2. 12, not 20"),
        ("Make a list .5 milligrams next item .25 milligrams", "• .5 milligrams\n• .25 milligrams"),
        ("New paragraph.", "\n\n"),
        ("New paragraph bring milk new paragraph", "\n\nBring milk\n\n"),
        ("Make a list. First, review the slides. Second, send the invitation.", "1. Review the slides\n2. Send the invitation"),
        ("Make a list apples next item pears", "• Apples\n• Pears"),
        ("Make a list. First, record 1.2. Second, call Sam.", "1. Record 1.2\n2. Call Sam"),
        ("Make a list. First, review draft 2. Second, print it.", "1. Review draft 2\n2. Print it"),
        ("Make a list. 1. Open it. 2. Close it.", "1. Open it\n2. Close it"),
        ("Make a list: room seven, room one hundred and twenty", "• Room seven\n• Room one hundred and twenty"),
        ("Make a list: apples, pears and milk.", "• Apples\n• Pears\n• Milk"),
        ("Make a list, first buy 1,200 envelopes, second print 12, not 20.", "1. Buy 1,200 envelopes\n2. Print 12, not 20"),
        ("Make a list, bullet point tea and coffee, next item bread and butter.", "• Tea and coffee\n• Bread and butter"),
        ("Make a list first ask for a second opinion second send the letter", "1. Ask for a second opinion\n2. Send the letter"),
        ("The slides are ready full stop new paragraph make a list first review the slide second send the invitation.",
         "The slides are ready.\n\n1. Review the slide\n2. Send the invitation"),
        ("Agenda full stop new paragraph make a list first call Sam second file receipts",
         "Agenda.\n\n1. Call Sam\n2. File receipts")
    ])
    func commandsReachTheFinishedTranscript(input: String, expected: String) {
        #expect(saved(input) == expected)
    }

    @Test(arguments: [
        ("Is the room ready question mark", "Is the room ready?"),
        ("Is the room ready. Question mark. yes it is", "Is the room ready? Yes it is"),
        ("That is great exclamation mark thank you", "That is great! Thank you"),
        ("That is great exclamation point", "That is great!"),
        ("Thanks comma everyone", "Thanks, everyone"),
        ("Thanks, comma, everyone", "Thanks, everyone"),
        ("Call Sam new line bring the slides", "Call Sam\nBring the slides"),
        ("Call Sam. New line. Bring the slides.", "Call Sam.\nBring the slides."),
        ("Call Sam newline bring the slides", "Call Sam\nBring the slides")
    ])
    func punctuationAndLineCommandsReachTheFinishedTranscript(input: String, expected: String) {
        #expect(saved(input) == expected)
    }

    @Test(arguments: [
        ("Make a checklist call Sam next item book the room", "☐ Call Sam\n☐ Book the room"),
        ("Make a check list. Call Sam. Next item, book the room.", "☐ Call Sam\n☐ Book the room"),
        ("Make a to-do list call Sam next item book the room", "☐ Call Sam\n☐ Book the room"),
        ("Make a to do list call Sam next item book the room", "☐ Call Sam\n☐ Book the room"),
        ("Make a todo list call Sam next item book the room", "☐ Call Sam\n☐ Book the room"),
        ("Make a checklist: milk, eggs and bread.", "☐ Milk\n☐ Eggs\n☐ Bread"),
        ("Make a checklist first call Sam second book the room", "☐ Call Sam\n☐ Book the room"),
        ("Make a numbered list apples next item pears", "1. Apples\n2. Pears"),
        ("Make a numbered list: apples, pears and milk.", "1. Apples\n2. Pears\n3. Milk"),
        ("Make a bullet list first call Sam second book the room", "• Call Sam\n• Book the room"),
        ("Make a bulleted list first call Sam second book the room", "• Call Sam\n• Book the room"),
        ("New list milk next item eggs", "• Milk\n• Eggs"),
        ("New list first call Sam second book the room", "• Call Sam\n• Book the room"),
        ("Make a checklist call Sam next item book the room end list thanks everyone",
         "☐ Call Sam\n☐ Book the room\nThanks everyone"),
        ("Make a list apples next item pears. End of list. See you there.", "• Apples\n• Pears\nSee you there."),
        ("Make a list apples new line pears", "• Apples\n• Pears"),
        ("Make a list apples next item pears new paragraph see you there", "• Apples\n• Pears\n\nSee you there")
    ])
    func listKindsAndListEndsReachTheFinishedTranscript(input: String, expected: String) {
        #expect(saved(input) == expected)
    }

    @Test(arguments: [
        "The bus came to a full stop. Start a new paragraph in the report.",
        "Remember to make a list of the slides.",
        "I want a new list of responsibilities next item is the schedule.",
        "First-degree AV block is on the first slide.",
        "The next item costs 1,200 dollars, not 1,020.",
        "Please use the words full stop here.",
        "I will make a list, first in pencil, second in ink.",
        "We reviewed a bullet point and the next item today.",
        "Make a list of reasons for a full stop.",
        "Make a list.",
        "Put a comma after the name.",
        "The question mark key is stuck.",
        "He added an exclamation mark.",
        "She placed a new line in the right arm.",
        "Use the words question mark here.",
        "At the end list the references.",
        "Make a checklist for the cath lab.",
        "Add it to the checklist.",
        "The refractory period is short.",
        "We need to make a numbered list of the slides.",
        "Placed new line in the right IJ.",
        "Patient needs new line.",
        "Discussed new line placement with family",
        "New line placed in the right IJ.",
        "The new line was inserted today.",
        "Needs new line access."
    ])
    func ordinaryWordsStayIntact(_ input: String) {
        #expect(saved(input) == input)
    }

    /// A line in clinical speech (an IV or central line) is not the "new line" command: the paper and the saved
    /// text both keep the words as spoken.
    @Test(arguments: [
        "Placed new line in the right IJ.",
        "Patient needs new line.",
        "Discussed new line placement with family",
        "New line placed in the right IJ.",
        "The new line was inserted today.",
        "Needs new line access."
    ])
    func aClinicalNewLineStaysOnThePaperToo(_ input: String) {
        let live = SpokenFormatting.live(confirmed: input, provisional: "")
        #expect(live.confirmed == input && live.provisional == "")
        let words = input.split(separator: " ")
        let confirmed = words.prefix(words.count / 2).joined(separator: " ")
        let provisional = words.dropFirst(words.count / 2).joined(separator: " ")
        let split = SpokenFormatting.live(confirmed: confirmed, provisional: provisional)
        let shown = split.confirmed + DictationText.separator(between: split.confirmed, and: split.provisional) + split.provisional
        #expect(shown == input)
    }

    @Test(arguments: [
        ("milk new line eggs", "milk\nEggs"),
        ("call Sam new line book the room", "call Sam\nBook the room"),
        ("milk new line is the room ready", "milk\nIs the room ready")
    ])
    func newLineAfterOrdinaryWordsIsStillACommand(input: String, expected: String) {
        #expect(saved(input) == expected)
        let live = SpokenFormatting.live(confirmed: input, provisional: "")
        #expect(live.confirmed == expected && live.provisional == "")
    }

    @Test(arguments: [
        ("Make a list of differentials: ACS, PE and dissection.", "Differentials:\n• ACS\n• PE\n• Dissection"),
        ("Make a numbered list of differentials: ACS, PE and dissection.",
         "Differentials:\n1. ACS\n2. PE\n3. Dissection"),
        ("Make a checklist of errands: milk, eggs and bread.", "Errands:\n☐ Milk\n☐ Eggs\n☐ Bread")
    ])
    func aListOfANamedThingKeepsItsHeadingOnItsOwnLine(input: String, expected: String) {
        #expect(saved(input) == expected)
        let live = SpokenFormatting.live(confirmed: input, provisional: "")
        #expect(live.confirmed == expected && live.provisional == "")
    }

    @Test func aCutOffSessionUsesBothSegmentsAndCancellationMakesNoEdit() {
        var flow = DictationFlow(limit: 300, warning: 30, tail: 0.25, confirmWait: 0.6)
        _ = flow.begin(mode: .hold, microphone: .granted, model: .ready, store: true, at: 0)
        _ = flow.words("Call Sam full", final: true)
        _ = flow.words("stop new paragraph bring slides", final: false)
        #expect(flow.text.shown == "Call Sam full stop new paragraph bring slides")
        var cancelled = flow
        #expect(cancelled.cancel().contains(.discard))
        #expect(flow.interrupted().contains(.save("Call Sam.\n\nBring slides")))
    }

    @Test @MainActor func aDictatedListOnAChecklistMakesOneUndoableEdit() throws {
        let original = try RTFCodec.encode(NSAttributedString(string: "☑ pack"))
        let list = try #require(saved("Make a list first bring twelve second leave twenty"))
        let edit = try #require(try NoteAddition.apply(words: list, to: original, typing: [:]))
        #expect(try RTFCodec.decode(edit.after).string == "☑ pack\n1. Bring twelve\n2. Leave twenty")
        #expect(NoteAddition.undo(before: edit.before, after: edit.after, current: edit.after) == original)
    }

    @Test func punctuationAndParagraphsFitTheirCaretWithoutExtraSpaces() throws {
        let caret = CaretDictation(text: "redblue", selection: NSRange(location: 3, length: 0))
        for (command, expected) in [("Full stop", ". "), ("New paragraph", "\n\n"),
                                    ("New paragraph stay new paragraph", "\n\nStay\n\n")] {
            let text = try #require(saved(command))
            let edit = try #require(caret.commit(text, preservingBoundaryBreaks: true))
            #expect(edit.text == expected)
        }
    }

    @Test func aDictatedListAtTheCaretStartsOnItsOwnLines() throws {
        let list = try #require(saved("Make a list, first call second write"))
        for (note, point, expected) in [
            ("☐ ", 2, "1. Call\n2. Write"),
            ("TasksToday", 5, "Tasks\n1. Call\n2. Write\nToday"),
            ("Tasks\n", 6, "Tasks\n1. Call\n2. Write")
        ] {
            let caret = CaretDictation(text: note, selection: NSRange(location: point, length: 0))
            let edit = try #require(caret.commit(list, preservingBoundaryBreaks: true))
            #expect((note as NSString).replacingCharacters(in: edit.range, with: edit.text) == expected)
        }
    }

    @Test func aDictatedChecklistAtTheCaretStartsOnItsOwnLines() throws {
        let list = try #require(saved("Make a checklist call Sam next item book the room"))
        for (note, point, expected) in [
            ("☐ ", 2, "☐ Call Sam\n☐ Book the room"),
            ("TasksToday", 5, "Tasks\n☐ Call Sam\n☐ Book the room\nToday"),
            ("Tasks\n", 6, "Tasks\n☐ Call Sam\n☐ Book the room")
        ] {
            let caret = CaretDictation(text: note, selection: NSRange(location: point, length: 0))
            let edit = try #require(caret.commit(list, preservingBoundaryBreaks: true))
            #expect((note as NSString).replacingCharacters(in: edit.range, with: edit.text) == expected)
        }
    }

    @Test func aDecimalFractionDoesNotAttachToAnEarlierNumber() {
        let caret = CaretDictation(text: "Dose 2", selection: NSRange(location: 6, length: 0))
        #expect(caret.commit(".5 mg", preservingBoundaryBreaks: true)?.text == " .5 mg")
        #expect(ListRules.ontoTheEnd(of: "Dose 2", words: ".5 mg")?.text == "\n.5 mg")
        var text = DictationText()
        text.receive("Dose 2", final: true)
        text.receive(".5 mg", final: false)
        #expect(text.shown == "Dose 2 .5 mg")
    }

    @Test @MainActor func aPeriodAppendsToTheWordsAndAnEmptyMarkerCanHoldANewList() throws {
        for (note, command, expected) in [
            ("Call Sam", "full stop", "Call Sam."),
            ("Call Sam.", "full stop new paragraph", "Call Sam.\n\n"),
            ("☑ apples\n☐ ", "make a list apples next item pears", "☑ apples\n• Apples\n• Pears")
        ] {
            let rtf = try RTFCodec.encode(NSAttributedString(string: note))
            let words = try #require(saved(command))
            let edit = try #require(try NoteAddition.apply(words: words, to: rtf, typing: [:]))
            #expect(try RTFCodec.decode(edit.after).string == expected)
        }
    }

    /// While the words come, a paper shows the formatting the save will apply. Each row: settled words, the
    /// guess, then what the paper shows in each ink.
    @Test(arguments: [
        ("Eggs and", "bread", "Eggs and", "bread"),
        ("", "", "", ""),
        ("", "call Sam", "", "call Sam"),
        ("The slides are ready full stop", "new paragraph make", "The slides are ready.", "\n\nMake"),
        ("ready full", "stop next", "ready", ". Next"),
        ("Make a list apples next item pears", "", "• Apples\n• Pears", ""),
        ("Make a list apples", "next item pears", "", "• Apples\n• Pears"),
        ("Make a checklist call Sam next item book the room", "next item send", "☐ Call Sam\n☐ Book the room",
         "\n☐ Send")
    ])
    func aPaperShowsTheFormattingWhileTheWordsCome(confirmed: String, provisional: String,
                                                   settled: String, guess: String) {
        let live = SpokenFormatting.live(confirmed: confirmed, provisional: provisional)
        #expect(live.confirmed == settled)
        #expect(live.provisional == guess)
    }

    /// The two inks, put together the way the views do, read as the text the save would write.
    @Test func theTwoInksTogetherAreTheFormattedWhole() {
        let confirmed = "The slides are ready full stop new paragraph make a list first review the slide"
        let provisional = "second send the invitation"
        let live = SpokenFormatting.live(confirmed: confirmed, provisional: provisional)
        let shown = live.confirmed + DictationText.separator(between: live.confirmed, and: live.provisional) + live.provisional
        #expect(shown == saved(confirmed + " " + provisional))
    }
}
