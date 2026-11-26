import Foundation
import Testing
@testable import ZtickiesCore

struct LinkEditingTests {
    /// "see docs here": "docs" (4..<8) links to example.com.
    private func linked() -> NSAttributedString {
        let text = NSMutableAttributedString(string: "see docs here")
        text.addAttribute(.link, value: URL(string: "https://example.com")!, range: NSRange(location: 4, length: 4))
        return text
    }

    @Test func aCaretInsideALinkChangesTheWholeLinkedWord() {
        for caret in [4, 6, 8] {
            let plan = LinkEditing.plan(selection: NSRange(location: caret, length: 0), in: linked())
            #expect(plan.applyRange == NSRange(location: 4, length: 4), "caret at \(caret)")
            #expect(plan.existing == "https://example.com")
            #expect(plan.removeRange == NSRange(location: 4, length: 4))
        }
    }

    @Test func aCaretOutsideALinkInsertsANewOneAndOffersNoRemove() {
        let plan = LinkEditing.plan(selection: NSRange(location: 1, length: 0), in: linked())
        #expect(plan == LinkPlan(applyRange: NSRange(location: 1, length: 0), existing: nil, removeRange: nil))
        let end = LinkEditing.plan(selection: NSRange(location: 13, length: 0), in: linked())
        #expect(end.applyRange == NSRange(location: 13, length: 0) && end.removeRange == nil)
        let empty = LinkEditing.plan(selection: NSRange(location: 0, length: 0), in: NSAttributedString(string: ""))
        #expect(empty.applyRange == NSRange(location: 0, length: 0) && empty.removeRange == nil)
    }

    @Test func aSelectionIsWhatApplyChangesAndRemoveTakesTheWholeLink() {
        let plan = LinkEditing.plan(selection: NSRange(location: 2, length: 4), in: linked())
        #expect(plan.applyRange == NSRange(location: 2, length: 4))
        #expect(plan.existing == "https://example.com")
        #expect(plan.removeRange == NSRange(location: 2, length: 6))
        let plain = LinkEditing.plan(selection: NSRange(location: 9, length: 4), in: linked())
        #expect(plain.removeRange == nil && plain.existing == nil)
    }

    @Test func anAddressWithoutASchemeGetsHTTPS() {
        #expect(LinkEditing.address(from: "example.com")?.absoluteString == "https://example.com")
        #expect(LinkEditing.address(from: "  www.example.com/a?b=c ")?.absoluteString == "https://www.example.com/a?b=c")
        #expect(LinkEditing.address(from: "example.com:8080/x")?.absoluteString == "https://example.com:8080/x")
        // An email address typed alone means "write to this person".
        #expect(LinkEditing.address(from: "a.b@example.com")?.absoluteString == "mailto:a.b@example.com")
        #expect(LinkEditing.address(from: "localhost:3000")?.absoluteString == "https://localhost:3000")
    }

    @Test func allowedAddressesStayAsTyped() {
        for typed in ["https://example.com", "http://example.com/x", "HTTPS://Example.com", "mailto:a@example.com", "tel:5551234", "tel:+15551234"] {
            #expect(LinkEditing.address(from: typed)?.absoluteString == typed, "\(typed)")
        }
    }

    @Test func otherAddressesAreRefused() {
        for typed in ["", "   ", "hello", "two words.com", "javascript:alert(1)", "file:///etc/hosts", "ftp://example.com",
                      "https://", "mailto:", "a@", "@example.com", ".com", "example."] {
            #expect(LinkEditing.address(from: typed) == nil, "\(typed)")
        }
    }
}
