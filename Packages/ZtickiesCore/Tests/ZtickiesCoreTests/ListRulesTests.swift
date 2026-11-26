import AppKit
import Foundation
import Testing
@testable import ZtickiesCore

/// M9: bullets, numbers and checkboxes are real characters at the start of a line.
@MainActor
struct ListRulesTests {
    private func apply(_ edits: [ListEdit], to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: edit.range, with: edit.text)
        }
        return result as String
    }

    private func whole(_ text: String) -> NSRange { NSRange(location: 0, length: (text as NSString).length) }
    private func caret(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }

    @Test func aLineIsAListLineOnlyWithItsMarkerAndASpace() {
        #expect(ListRules.prefix(of: "• milk") == ListPrefix(marker: .bullet, length: 2))
        #expect(ListRules.prefix(of: "☐ milk") == ListPrefix(marker: .unchecked, length: 2))
        #expect(ListRules.prefix(of: "☑ milk") == ListPrefix(marker: .checked, length: 2))
        #expect(ListRules.prefix(of: "1. milk") == ListPrefix(marker: .number(1), length: 3))
        #expect(ListRules.prefix(of: "12. milk") == ListPrefix(marker: .number(12), length: 4))
        #expect(ListRules.prefix(of: "999. milk") == ListPrefix(marker: .number(999), length: 5))
        #expect(ListRules.prefix(of: "1. ") == ListPrefix(marker: .number(1), length: 3))
        // A year at the start of a line is not a list.
        #expect(ListRules.prefix(of: "2026. A year") == nil)
        #expect(ListRules.prefix(of: "•milk") == nil)
        #expect(ListRules.prefix(of: "1.5 litres") == nil)
        #expect(ListRules.prefix(of: "1.") == nil)
        #expect(ListRules.prefix(of: "milk • eggs") == nil)
        #expect(ListRules.prefix(of: "") == nil)
    }

    @Test func typingShortcutsBecomeMarkers() {
        #expect(ListRules.shortcut(typed: "- ") == "• ")
        #expect(ListRules.shortcut(typed: "[] ") == "☐ ")
        // "1. " is already its own marker, and a dash later in the line is only a dash.
        #expect(ListRules.shortcut(typed: "1. ") == nil)
        #expect(ListRules.shortcut(typed: "a - ") == nil)
        #expect(ListRules.shortcut(typed: "-") == nil)
    }

    @Test func returnContinuesAList() {
        #expect(ListRules.newline(in: "☐ milk", selection: caret(6)) == ListEdit(range: caret(6), text: "\n☐ "))
        // A new item under a ticked one starts unticked.
        #expect(ListRules.newline(in: "☑ milk", selection: caret(6)) == ListEdit(range: caret(6), text: "\n☐ "))
        #expect(ListRules.newline(in: "• a", selection: caret(3)) == ListEdit(range: caret(3), text: "\n• "))
        #expect(ListRules.newline(in: "3. a", selection: caret(4)) == ListEdit(range: caret(4), text: "\n4. "))
        // In the middle of an item, the rest of the line becomes the next item.
        #expect(ListRules.newline(in: "• ab", selection: caret(3)) == ListEdit(range: caret(3), text: "\n• "))
        // A selection is replaced by the break.
        #expect(ListRules.newline(in: "• abc", selection: NSRange(location: 3, length: 2))
                == ListEdit(range: NSRange(location: 3, length: 2), text: "\n• "))
    }

    @Test func returnOnAnEmptyItemEndsTheList() {
        let text = "☐ milk\n☐ "
        let edit = ListRules.newline(in: text, selection: caret(9))
        #expect(edit == ListEdit(range: NSRange(location: 7, length: 2), text: ""))
        #expect(apply([edit!], to: text) == "☐ milk\n")
        // The same on a line in the middle: the line stays, its marker goes.
        #expect(ListRules.newline(in: "• a\n• \n• c", selection: caret(6))
                == ListEdit(range: NSRange(location: 4, length: 2), text: ""))
    }

    @Test func returnOutsideAListOrInsideTheMarkerIsAPlainReturn() {
        #expect(ListRules.newline(in: "milk", selection: caret(4)) == nil)
        #expect(ListRules.newline(in: "• a", selection: caret(1)) == nil)
        #expect(ListRules.newline(in: "• a", selection: caret(0)) == nil)
        #expect(ListRules.newline(in: "", selection: caret(0)) == nil)
    }

    @Test func backspaceRightAfterTheMarkerRemovesTheWholeMarker() {
        #expect(ListRules.backspace(in: "• a", selection: caret(2)) == ListEdit(range: NSRange(location: 0, length: 2), text: ""))
        #expect(ListRules.backspace(in: "x\n12. a", selection: caret(6)) == ListEdit(range: NSRange(location: 2, length: 4), text: ""))
        #expect(ListRules.backspace(in: "• a", selection: caret(3)) == nil)
        #expect(ListRules.backspace(in: "• a", selection: NSRange(location: 2, length: 1)) == nil)
        #expect(ListRules.backspace(in: "a", selection: caret(1)) == nil)
    }

    @Test func theFormatBarTurnsLinesIntoAListAndBack() {
        let plain = "milk\neggs"
        let boxes = apply(ListRules.toggle(.checkbox, in: plain, selection: whole(plain)), to: plain)
        #expect(boxes == "☐ milk\n☐ eggs")
        #expect(apply(ListRules.toggle(.checkbox, in: boxes, selection: whole(boxes)), to: boxes) == plain)
        let bullets = apply(ListRules.toggle(.bullet, in: boxes, selection: whole(boxes)), to: boxes)
        #expect(bullets == "• milk\n• eggs")
        let numbers = apply(ListRules.toggle(.number, in: bullets, selection: whole(bullets)), to: bullets)
        #expect(numbers == "1. milk\n2. eggs")
        // Only the caret's line changes when nothing is selected.
        #expect(apply(ListRules.toggle(.bullet, in: plain, selection: caret(6)), to: plain) == "milk\n• eggs")
        // An empty note gets a first marker.
        #expect(apply(ListRules.toggle(.checkbox, in: "", selection: caret(0)), to: "") == "☐ ")
    }

    @Test func aTickSurvivesTheChecklistButtonAndNumbersFollowTheLineAbove() {
        let mixed = "☑ a\nb"
        #expect(apply(ListRules.toggle(.checkbox, in: mixed, selection: whole(mixed)), to: mixed) == "☑ a\n☐ b")
        let after = "4. x\ny\nz"
        #expect(apply(ListRules.toggle(.number, in: after, selection: NSRange(location: 5, length: 3)), to: after) == "4. x\n5. y\n6. z")
        // Blank lines inside a selection of several lines stay blank.
        let gaps = "a\n\nb"
        #expect(apply(ListRules.toggle(.bullet, in: gaps, selection: whole(gaps)), to: gaps) == "• a\n\n• b")
    }

    @Test func aClickOnTheBoxTicksAndUnticksIt() {
        let text = "☐ a\n☑ b"
        #expect(ListRules.tick(in: text, at: 0) == ListEdit(range: NSRange(location: 0, length: 1), text: "☑"))
        #expect(ListRules.tick(in: text, at: 4) == ListEdit(range: NSRange(location: 4, length: 1), text: "☐"))
        #expect(ListRules.tick(in: text, at: 2) == nil)
        #expect(ListRules.tick(in: "a ☐ b", at: 2) == nil)
        #expect(ListRules.tick(in: "• a", at: 0) == nil)
        #expect(ListRules.box(in: text, line: 5) == 4)
        #expect(ListRules.box(in: "• a", line: 1) == nil)
    }

    @Test func numbersStayInStepAfterAnEdit() {
        let gap = "1. a\n3. b\n4. c"
        #expect(apply(ListRules.renumber(in: gap, around: 0), to: gap) == "1. a\n2. b\n3. c")
        #expect(apply(ListRules.renumber(in: gap, around: 12), to: gap) == "1. a\n2. b\n3. c")
        // The first number of a run is the owner's choice.
        let late = "5. a\n5. b"
        #expect(apply(ListRules.renumber(in: late, around: 6), to: late) == "5. a\n6. b")
        let wider = "9. a\n9. b\n8. c"
        #expect(apply(ListRules.renumber(in: wider, around: 0), to: wider) == "9. a\n10. b\n11. c")
        // A blank line ends a run, and a plain line is never touched.
        let apart = "1. a\n\n3. b"
        #expect(ListRules.renumber(in: apart, around: 0).isEmpty)
        #expect(ListRules.renumber(in: apart, around: 5).isEmpty)
        #expect(ListRules.renumber(in: "1. a\n2. b", around: 0).isEmpty)
    }

    /// Every line of a numbered list shows its words at one column, so the list's lines are found together.
    @Test func aNumberedLineKnowsTheRestOfItsList() {
        func run(_ text: String, at location: Int) -> NumberRun? {
            let string = text as NSString
            return ListRules.numberRun(in: string, paragraph: string.paragraphRange(for: caret(location)))
        }
        let list = "Title\n1. one\n2. two\n10. ten\nAfter"
        let lines = NSRange(location: 6, length: ("1. one\n2. two\n10. ten\n" as NSString).length)
        // From any of its lines, the same list: its first to its last numbered line, and every number in it.
        #expect(run(list, at: 6) == NumberRun(range: lines, numbers: [1, 2, 10]))
        #expect(run(list, at: 15) == NumberRun(range: lines, numbers: [1, 2, 10]))
        #expect(run(list, at: 22) == NumberRun(range: lines, numbers: [1, 2, 10]))
        // A line that is not numbered has no list.
        #expect(run(list, at: 0) == nil)
        #expect(run(list, at: 30) == nil)
        // A blank line, or a line of another kind, ends a list.
        #expect(run("1. a\n\n2. b", at: 0)?.numbers == [1])
        #expect(run("1. a\n• b\n2. c", at: 9)?.numbers == [2])
        // The last line needs no line break, and a list may be one line.
        #expect(run("9. a\n10. b", at: 5) == NumberRun(range: NSRange(location: 0, length: 10), numbers: [9, 10]))
        #expect(run("1. a", at: 0) == NumberRun(range: NSRange(location: 0, length: 4), numbers: [1]))
        // A year at the start of a line is not a number of the list.
        #expect(run("1. a\n2024. b", at: 0)?.numbers == [1])
    }

    @Test func aPastedListMarkerBecomesOurs() {
        #expect(ListRules.foreignMarker("\t•\tList item")! == (3, "• "))
        #expect(ListRules.foreignMarker("\t1.\tOne")! == (4, "1. "))
        #expect(ListRules.foreignMarker("\t12)\tTwelve")! == (5, "12. "))
        // The web importer writes a numbered item without its dot.
        #expect(ListRules.foreignMarker("\t2\tTwo")! == (3, "2. "))
        // Nested levels are flattened in v1.
        #expect(ListRules.foreignMarker("\t\t◦\tNested")! == (4, "• "))
        #expect(ListRules.foreignMarker("\t☑\tDone")! == (3, "☑ "))
        #expect(ListRules.foreignMarker("plain") == nil)
        #expect(ListRules.foreignMarker("\tindented words, then a tab\tx") == nil)
    }

    /// Text the way another app hands over a list: lines that carry the system's list structure.
    /// The web importer itself is exercised by the editor check, not here: its cold start holds the main
    /// thread for seconds and starves the timing tests of this package.
    private func foreignList(_ lines: [String], _ format: NSTextList.MarkerFormat = .decimal, from start: Int = 1,
                             after: String = "") -> NSAttributedString {
        let list = NSTextList(markerFormat: format, options: 0)
        list.startingItemNumber = start
        let style = NSMutableParagraphStyle()
        style.textLists = [list]
        let text = NSMutableAttributedString(string: lines.joined(), attributes: [.paragraphStyle: style])
        text.append(NSAttributedString(string: after))
        return text
    }

    @Test func aPastedListThatKeepsItsMarkersInTheTextTakesOurs() {
        // The web importer writes TAB, marker, TAB, and a number without its dot.
        let web = foreignList(["\t1\tOne\n", "\t2\tTwo\n"], after: "After\n")
        #expect(ListRules.adoptingForeignLists(web).string == "1. One\n2. Two\nAfter\n")
        let bullets = foreignList(["\t•\tMilk\n", "\t•\tEggs"], .disc)
        #expect(ListRules.adoptingForeignLists(bullets).string == "• Milk\n• Eggs")
        // A tab in text that carries no list structure is only a tab.
        let plain = NSAttributedString(string: "\tA tab\tis only a tab")
        #expect(ListRules.adoptingForeignLists(plain).string == "\tA tab\tis only a tab")
    }

    @Test func aPastedListThatCarriesOnlyItsStructureGetsItsMarkersBack() {
        // The RTF reader removes the marker from the text; the list structure says what it was.
        #expect(ListRules.adoptingForeignLists(foreignList(["Alpha\n", "Beta\n"], after: "After")).string == "1. Alpha\n2. Beta\nAfter")
        #expect(ListRules.adoptingForeignLists(foreignList(["Alpha\n", "Beta"], from: 4)).string == "4. Alpha\n5. Beta")
        #expect(ListRules.adoptingForeignLists(foreignList(["Alpha\n", "Beta"], .lowercaseRoman)).string == "1. Alpha\n2. Beta")
        #expect(ListRules.adoptingForeignLists(foreignList(["Milk\n", "Eggs"], .disc)).string == "• Milk\n• Eggs")
        #expect(ListRules.adoptingForeignLists(foreignList(["Milk\n", "Eggs"], .hyphen)).string == "• Milk\n• Eggs")
        #expect(ListRules.adoptingForeignLists(foreignList(["Milk"], .box)).string == "☐ Milk")
    }

    @Test func listsAndTicksSurviveTheFileFormat() throws {
        let text = "☐ milk\n☑ eggs\n• bread\n1. one\n2. two"
        let back = try RTFCodec.decode(RTFCodec.encode(NSAttributedString(string: text)))
        #expect(back.string == text)
        // A list copied from a rich-text app comes through the same reader, whichever form that reader hands over.
        let copied = try RTFCodec.decode(RTFCodec.encode(foreignList(["\t1.\tOne\n", "\t2.\tTwo"])))
        let pasted = ListRules.adoptingForeignLists(copied)
        #expect(pasted.string == "1. One\n2. Two")
    }
}
