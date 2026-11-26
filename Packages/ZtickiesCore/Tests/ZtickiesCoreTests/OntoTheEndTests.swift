import Foundation
import Testing
@testable import ZtickiesCore

/// Words dictated onto a card go onto the end of its note, as the next line or the next item of its list
/// (docs/plans/2026-11-18-open-board-pointer-plan.md, R10).
struct OntoTheEndTests {
    private func apply(_ edit: ListEdit?, to text: String) -> String? {
        guard let edit else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
    }

    private func end(_ text: String) -> NSRange { NSRange(location: (text as NSString).length, length: 0) }

    @Test func anEmptyNoteTakesTheWordsAsItsFirstLine() {
        #expect(ListRules.ontoTheEnd(of: "", words: "milk") == ListEdit(range: NSRange(location: 0, length: 0), text: "milk"))
    }

    @Test func aPlainLastLineIsFollowedByANewLine() {
        let note = "Shopping"
        #expect(ListRules.ontoTheEnd(of: note, words: "milk") == ListEdit(range: end(note), text: "\nmilk"))
    }

    @Test func aBulletIsFollowedByTheNextBullet() {
        let note = "• eggs"
        #expect(ListRules.ontoTheEnd(of: note, words: "milk") == ListEdit(range: end(note), text: "\n• milk"))
    }

    @Test func anUncheckedItemIsFollowedByTheNextItem() {
        let note = "☐ eggs"
        #expect(ListRules.ontoTheEnd(of: note, words: "milk") == ListEdit(range: end(note), text: "\n☐ milk"))
    }

    @Test func aCheckedItemIsFollowedByAnUncheckedOne() {
        let note = "☑ eggs"
        #expect(ListRules.ontoTheEnd(of: note, words: "milk") == ListEdit(range: end(note), text: "\n☐ milk"))
    }

    @Test func numberThreeIsFollowedByFour() {
        let note = "1. a\n2. b\n3. eggs"
        #expect(ListRules.ontoTheEnd(of: note, words: "milk") == ListEdit(range: end(note), text: "\n4. milk"))
    }

    @Test func numberNineHundredNinetyNineIsFollowedByAPlainLine() {
        let note = "999. eggs"
        #expect(ListRules.ontoTheEnd(of: note, words: "milk") == ListEdit(range: end(note), text: "\nmilk"))
    }

    @Test func anEmptyLastItemIsFilledInPlace() {
        let note = "☐ eggs\n☐ "
        let edit = ListRules.ontoTheEnd(of: note, words: "milk")
        #expect(edit == ListEdit(range: end(note), text: "milk"))
        #expect(apply(edit, to: note) == "☐ eggs\n☐ milk")
    }

    @Test func blankLinesAfterTheLastTextStayAfterTheWords() {
        let note = "☐ eggs\n\n  \n"
        let edit = ListRules.ontoTheEnd(of: note, words: "milk")
        #expect(edit == ListEdit(range: NSRange(location: 6, length: 0), text: "\n☐ milk"))
        #expect(apply(edit, to: note) == "☐ eggs\n☐ milk\n\n  \n")
    }

    @Test func emptyWordsGiveNoEdit() {
        #expect(ListRules.ontoTheEnd(of: "☐ eggs", words: "") == nil)
        #expect(ListRules.ontoTheEnd(of: "☐ eggs", words: "  \n ") == nil)
    }

    @Test func wordsWithSpacesAroundThemAreTrimmed() {
        let note = "• eggs"
        #expect(ListRules.ontoTheEnd(of: note, words: "  milk and bread \n") == ListEdit(range: end(note), text: "\n• milk and bread"))
    }

    @Test func aRightToLeftLastLineKeepsTheMarkerRule() {
        let note = "☐ بيض"
        #expect(ListRules.ontoTheEnd(of: note, words: "حليب") == ListEdit(range: end(note), text: "\n☐ حليب"))
        let numbered = "2. بيض"
        #expect(ListRules.ontoTheEnd(of: numbered, words: "حليب") == ListEdit(range: end(numbered), text: "\n3. حليب"))
    }
}
