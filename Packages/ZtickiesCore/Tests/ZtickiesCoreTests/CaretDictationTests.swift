import Foundation
import Testing
@testable import ZtickiesCore

/// A dictation into the sticky open in Focus goes in at the caret and replaces a selection. The live words show in
/// the editor while the person speaks; at the release the original text comes back and the words go in as one edit;
/// a cancel gives the original text and selection back exactly (docs/plans/2026-11-18-open-board-pointer-plan.md,
/// R18, task 17).
struct CaretDictationTests {
    private func apply(_ edit: ListEdit, to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
    }

    private func range(_ location: Int, _ length: Int = 0) -> NSRange { NSRange(location: location, length: length) }

    private let note = "Hello world"

    // MARK: The final edit

    @Test func aCaretInTheMiddleTakesTheWordsThere() {
        let caret = CaretDictation(text: note, selection: range(6))
        // A space is already before the caret; a letter follows it, so a space goes after the words.
        #expect(caret.commit("big") == ListEdit(range: range(6), text: "big "))
        #expect(apply(caret.commit("big")!, to: note) == "Hello big world")
    }

    @Test func aSelectionIsReplacedByTheWords() {
        let caret = CaretDictation(text: note, selection: range(6, 5))
        #expect(caret.commit("there") == ListEdit(range: range(6, 5), text: "there"))
        #expect(apply(caret.commit("there")!, to: note) == "Hello there")
    }

    @Test func aCaretAtTheEndAddsTheWordsAtTheEnd() {
        let caret = CaretDictation(text: note, selection: range(11))
        #expect(caret.commit(" again") == ListEdit(range: range(11), text: " again"))
    }

    @Test func aCaretAtTheStartAddsTheWordsAtTheStart() {
        let caret = CaretDictation(text: note, selection: range(0))
        #expect(caret.commit("Oh") == ListEdit(range: range(0), text: "Oh "))
    }

    @Test func theWholeTextSelectedIsReplacedWhole() {
        let caret = CaretDictation(text: note, selection: range(0, 11))
        #expect(caret.commit("Bye") == ListEdit(range: range(0, 11), text: "Bye"))
        #expect(apply(caret.commit("Bye")!, to: note) == "Bye")
    }

    @Test func aSelectionPastTheEndIsHeldToTheText() {
        #expect(CaretDictation(text: note, selection: range(20)).selection == range(11))
        #expect(CaretDictation(text: note, selection: range(8, 10)).selection == range(8, 3))
    }

    @Test func anEmptyNoteTakesTheWords() {
        let caret = CaretDictation(text: "", selection: range(0))
        #expect(caret.commit("milk") == ListEdit(range: range(0), text: "milk"))
    }

    @Test func theWordsAreTrimmed() {
        let caret = CaretDictation(text: note, selection: range(6))
        #expect(caret.commit("  big \n") == ListEdit(range: range(6), text: "big "))
    }

    @Test func emptyWordsMakeNoEditAndRestoreTheSelection() {
        var caret = CaretDictation(text: note, selection: range(6, 5))
        var shown = note
        shown = apply(caret.show(confirmed: "", provisional: "").edit, to: shown)
        shown = apply(caret.show(confirmed: "", provisional: "there").edit, to: shown)
        #expect(caret.commit("") == nil)
        #expect(caret.commit(" \n ") == nil)
        let restore = caret.restore()
        #expect(apply(restore.edit, to: shown) == note)
        #expect(restore.selection == range(6, 5))
    }

    // MARK: The live words

    @Test func theHoldTakesTheSelectionOut() {
        var caret = CaretDictation(text: note, selection: range(6, 5))
        let shown = caret.show(confirmed: "", provisional: "")
        #expect(shown.edit == ListEdit(range: range(6, 5), text: ""))
        #expect(apply(shown.edit, to: note) == "Hello ")
        #expect(caret.live == range(6))
    }

    @Test func theLiveRangeGrowsAndShrinksAsProvisionalWordsChange() {
        var caret = CaretDictation(text: note, selection: range(6))
        var shown = apply(caret.show(confirmed: "", provisional: "").edit, to: note)
        #expect(shown == note && caret.live == range(6))

        // The live range holds the space added after the words too.
        shown = apply(caret.show(confirmed: "", provisional: "big").edit, to: shown)
        #expect(shown == "Hello big world" && caret.live == range(6, 4))

        shown = apply(caret.show(confirmed: "", provisional: "bigger one").edit, to: shown)
        #expect(shown == "Hello bigger one world" && caret.live == range(6, 11))

        // A provisional guess that the engine takes back makes the live range shorter.
        shown = apply(caret.show(confirmed: "", provisional: "bi").edit, to: shown)
        #expect(shown == "Hello bi world" && caret.live == range(6, 3))

        shown = apply(caret.show(confirmed: "big", provisional: "and bold").edit, to: shown)
        #expect(shown == "Hello big and bold world" && caret.live == range(6, 13))

        shown = apply(caret.show(confirmed: "", provisional: "").edit, to: shown)
        #expect(shown == note && caret.live == range(6))
    }

    @Test func eachLiveEditReplacesTheLastLiveWordsOnly() {
        var caret = CaretDictation(text: note, selection: range(6))
        _ = caret.show(confirmed: "", provisional: "big")
        #expect(caret.show(confirmed: "big", provisional: "and").edit == ListEdit(range: range(6, 4), text: "big and "))
    }

    @Test func theProvisionalWordsAndTheirSpaceAreMarked() {
        var caret = CaretDictation(text: note, selection: range(6))
        let shown = caret.show(confirmed: "big", provisional: "and bold")
        #expect(shown.edit.text == "big and bold ")
        // " and bold": the space before the provisional words goes with them, as the slip draws it. The space added
        // after the words is not marked.
        #expect(shown.provisional == range(9, 9))
    }

    @Test func onlyProvisionalWordsAreAllMarked() {
        var caret = CaretDictation(text: note, selection: range(6))
        #expect(caret.show(confirmed: "", provisional: "big").provisional == range(6, 3))
    }

    @Test func onlyConfirmedWordsMarkNothing() {
        var caret = CaretDictation(text: note, selection: range(6))
        #expect(caret.show(confirmed: "big", provisional: "").provisional == range(9, 0))
    }

    @Test func noSpaceGoesBeforePunctuation() {
        var caret = CaretDictation(text: note, selection: range(6))
        let shown = caret.show(confirmed: "big", provisional: ".")
        #expect(shown.edit.text == "big. ")
        #expect(shown.provisional == range(9, 1))
    }

    @Test func theLiveWordsAreTrimmedAsTheFinalWordsAre() {
        var caret = CaretDictation(text: note, selection: range(6))
        let shown = caret.show(confirmed: " big ", provisional: " and ")
        #expect(shown.edit.text == "big and ")
        #expect(caret.commit(" big and ")?.text == shown.edit.text)
    }

    @Test func rangesCountUTF16Units() {
        var caret = CaretDictation(text: "a😀b", selection: range(3))
        let shown = caret.show(confirmed: "", provisional: "é😀")
        // A space each side: the emoji before is not whitespace, the letter after is a letter.
        #expect(caret.live == range(3, 5))
        #expect(apply(shown.edit, to: "a😀b") == "a😀 é😀 b")
        #expect(apply(caret.restore().edit, to: "a😀 é😀 b") == "a😀b")
    }

    // MARK: Cancel and release

    @Test func aCancelGivesTheOriginalTextAndSelectionExactly() {
        for selection in [range(0), range(6), range(11), range(6, 5), range(0, 11)] {
            var caret = CaretDictation(text: note, selection: selection)
            var shown = note
            for (confirmed, provisional) in [("", ""), ("", "one"), ("one", "two three"), ("one two", "")] {
                shown = apply(caret.show(confirmed: confirmed, provisional: provisional).edit, to: shown)
            }
            let restore = caret.restore()
            #expect(apply(restore.edit, to: shown) == note)
            #expect(restore.selection == selection)
        }
    }

    @Test func aCancelBeforeAnyLiveWordChangesNothing() {
        let caret = CaretDictation(text: note, selection: range(6, 5))
        let restore = caret.restore()
        #expect(restore.edit == ListEdit(range: range(6, 5), text: "world"))
        #expect(apply(restore.edit, to: note) == note)
        #expect(restore.selection == range(6, 5))
    }

    @Test func theReleaseRestoresThenTakesTheWordsOnce() {
        var caret = CaretDictation(text: note, selection: range(6, 5))
        var shown = apply(caret.show(confirmed: "", provisional: "").edit, to: note)
        shown = apply(caret.show(confirmed: "there", provisional: "now").edit, to: shown)
        let original = apply(caret.restore().edit, to: shown)
        #expect(original == note)
        #expect(apply(caret.commit("there now")!, to: original) == "Hello there now")
    }

    // MARK: The spaces around the words

    @Test func aSpaceGoesBeforeTheWordsAfterAWord() {
        let caret = CaretDictation(text: "Hello", selection: range(5))
        #expect(caret.commit("big") == ListEdit(range: range(5), text: " big"))
        #expect(apply(caret.commit("big")!, to: "Hello") == "Hello big")
    }

    @Test func noSpaceGoesBeforeTheWordsAfterASpace() {
        let caret = CaretDictation(text: "Hello ", selection: range(6))
        #expect(caret.commit("big") == ListEdit(range: range(6), text: "big"))
    }

    @Test func noSpaceGoesBeforeTheWordsAtTheStartOfTheText() {
        let caret = CaretDictation(text: "Hello", selection: range(0))
        #expect(caret.commit("Oh") == ListEdit(range: range(0), text: "Oh "))
        #expect(apply(caret.commit("Oh")!, to: "Hello") == "Oh Hello")
    }

    @Test func noSpaceGoesBeforeTheWordsAtTheStartOfALine() {
        let caret = CaretDictation(text: "Milk\neggs", selection: range(5))
        #expect(caret.commit("bread") == ListEdit(range: range(5), text: "bread "))
        #expect(apply(caret.commit("bread")!, to: "Milk\neggs") == "Milk\nbread eggs")
    }

    @Test func noSpaceGoesAfterTheWordsBeforeALineBreak() {
        let caret = CaretDictation(text: "Milk\neggs", selection: range(4))
        #expect(caret.commit("bread") == ListEdit(range: range(4), text: " bread"))
        #expect(apply(caret.commit("bread")!, to: "Milk\neggs") == "Milk bread\neggs")
    }

    @Test func noSpaceGoesAfterTheWordsAtTheEndOfTheText() {
        let caret = CaretDictation(text: "Hello", selection: range(5))
        #expect(caret.commit("big")?.text.hasSuffix(" ") == false)
    }

    @Test func noSpaceGoesAfterTheWordsBeforeAFullStopOrAComma() {
        let text = "Milk, eggs."
        let beforeComma = CaretDictation(text: text, selection: range(4))
        #expect(beforeComma.commit("bread") == ListEdit(range: range(4), text: " bread"))
        #expect(apply(beforeComma.commit("bread")!, to: text) == "Milk bread, eggs.")
        let beforeStop = CaretDictation(text: text, selection: range(10))
        #expect(beforeStop.commit("too") == ListEdit(range: range(10), text: " too"))
        #expect(apply(beforeStop.commit("too")!, to: text) == "Milk, eggs too.")
    }

    @Test func noSpaceGoesAfterAnOpeningBracketOrQuote() {
        for opener in ["(", "[", "{", "\u{201C}", "\u{2018}", "\u{00AB}"] {
            let text = "say " + opener
            let caret = CaretDictation(text: text, selection: range((text as NSString).length))
            #expect(caret.commit("big") == ListEdit(range: range((text as NSString).length), text: "big"))
        }
    }

    @Test func anEmptyNoteTakesTheWordsWithNoSpace() {
        let caret = CaretDictation(text: "", selection: range(0))
        #expect(caret.commit("milk") == ListEdit(range: range(0), text: "milk"))
    }

    @Test func aSelectionBetweenSpacesTakesNoSpace() {
        let text = "one two three"
        let caret = CaretDictation(text: text, selection: range(4, 3))
        #expect(caret.commit("big") == ListEdit(range: range(4, 3), text: "big"))
        #expect(apply(caret.commit("big")!, to: text) == "one big three")
    }

    @Test func aSelectionInsideAWordTakesASpaceEachSide() {
        let text = "abcdef"
        let caret = CaretDictation(text: text, selection: range(2, 2))
        #expect(caret.commit("big") == ListEdit(range: range(2, 2), text: " big "))
        #expect(apply(caret.commit("big")!, to: text) == "ab big ef")
    }

    @Test func theCharacterAfterASelectionDecidesTheSpaceAfter() {
        // "two" is selected; the character after the selection is a space, the one after the caret's start a letter.
        let caret = CaretDictation(text: "one two, three", selection: range(4, 3))
        #expect(caret.commit("big") == ListEdit(range: range(4, 3), text: "big"))
    }

    @Test func theWordsThemselvesAreNotChanged() {
        let caret = CaretDictation(text: note, selection: range(6))
        #expect(caret.commit("iPhone, OK.") == ListEdit(range: range(6), text: "iPhone, OK. "))
    }

    @Test func theLiveWordsTakeTheSameSpacesAsTheFinalEdit() {
        var caret = CaretDictation(text: "abcdef", selection: range(3))
        let shown = caret.show(confirmed: "big", provisional: "one")
        #expect(shown.edit == ListEdit(range: range(3), text: " big one "))
        #expect(caret.live == range(3, 9))
        // " one": the provisional words and their space; neither added space is marked.
        #expect(shown.provisional == range(7, 4))
        #expect(caret.show(confirmed: "big one", provisional: "").edit == ListEdit(range: range(3, 9), text: " big one "))
        #expect(caret.commit("big one")?.text == " big one ")
    }

    @Test func noLiveWordsShowNoSpaces() {
        var caret = CaretDictation(text: "abcdef", selection: range(3))
        _ = caret.show(confirmed: "", provisional: "big")
        #expect(caret.live == range(3, 5))
        let shown = caret.show(confirmed: "", provisional: "")
        #expect(shown.edit == ListEdit(range: range(3, 5), text: ""))
        #expect(caret.live == range(3))
    }

    @Test func onlyProvisionalWordsAfterAWordAreMarkedWithoutTheAddedSpace() {
        var caret = CaretDictation(text: "Hello", selection: range(5))
        let shown = caret.show(confirmed: "", provisional: "big")
        #expect(shown.edit.text == " big")
        #expect(shown.provisional == range(6, 3))
    }

    @Test func aCancelWithAddedSpacesGivesTheOriginalTextAndSelectionExactly() {
        let text = "ab cd\nef."
        for selection in [range(0), range(1), range(2), range(5), range(6), range(8), range(9), range(1, 3), range(0, 9)] {
            var caret = CaretDictation(text: text, selection: selection)
            var shown = text
            for (confirmed, provisional) in [("", ""), ("", "one"), ("one", "two"), ("one two", ""), ("", "")] {
                shown = apply(caret.show(confirmed: confirmed, provisional: provisional).edit, to: shown)
            }
            let restore = caret.restore()
            #expect(apply(restore.edit, to: shown) == text)
            #expect(restore.selection == selection)
        }
    }

    @Test func theCommitIsOneEditWhoseRangeTakesTheWordsAndSpacesOutWhole() {
        // The editor's undo of the commit takes out the inserted range and puts the selection back: the exact
        // earlier text.
        let text = "abcdef"
        let caret = CaretDictation(text: text, selection: range(2, 2))
        let edit = caret.commit("big")!
        let after = apply(edit, to: text)
        let inserted = NSRange(location: edit.range.location, length: (edit.text as NSString).length)
        #expect((after as NSString).replacingCharacters(in: inserted, with: caret.taken) == text)
    }
}
