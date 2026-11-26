import Foundation
import CoreGraphics
import Testing
@testable import ZtickiesCore

@MainActor
struct EditorTests {
    @Test func focusFitsScreenAndGrowsOnlyToItsLimit() {
        let metrics = FocusMetrics(widthFraction: 0.34, minimumWidth: 400, maximumWidth: 560,
                                   minimumHeightRatio: 0.82, maximumHeightFraction: 0.72, verticalOffset: 20)
        let screen = CGSize(width: 1728, height: 1117)
        let visible = CGRect(x: 0, y: 38, width: 1728, height: 1025)
        let small = FocusLayout.frame(screenSize: screen, visibleArea: visible, contentHeight: 100, metrics: metrics)
        #expect(small.width == 560)
        #expect(abs(small.height - 459.2) < 0.01)
        #expect(small.midX == 864)
        #expect(small.midY == visible.midY - 20)
        let tall = FocusLayout.frame(screenSize: screen, visibleArea: visible, contentHeight: 4000, metrics: metrics)
        #expect(abs(tall.height - 804.24) < 0.01)
        let narrow = FocusLayout.frame(screenSize: CGSize(width: 1280, height: 800),
                                      visibleArea: CGRect(x: 0, y: 0, width: 1280, height: 800), contentHeight: 0, metrics: metrics)
        #expect(abs(narrow.width - 435.2) < 0.01)
    }

    @Test func htmlKeepsSemanticFormattingButNoResources() {
        let html = """
        <html><head><style>@import 'https://resource.invalid/x';</style></head><body>
        <p onclick="bad()" style="font:40px Papyrus;color:red;background-image:url(https://resource.invalid/x)">
        <b>Bold</b> <span style="font-weight:700;font-style:italic;text-decoration:underline line-through">Both</span>
        <a href="https://example.invalid/?a=1&amp;b=2" onclick="bad()">Link</a></p>
        <img src="https://resource.invalid/i"><iframe src="https://resource.invalid/f">Hidden</iframe>
        <script>bad()</script><ol start="3"><li>One</li><li>Two</li></ol></body></html>
        """
        let fragment = HTMLPasteSanitizer.sanitize(html)
        #expect(fragment.contains("<b>Bold</b>"))
        #expect(fragment.contains("<b><i><u><s>Both</s></u></i></b>"))
        #expect(fragment.contains("https://example.invalid/?a=1&amp;b=2"))
        #expect(fragment.contains("<ol start=\"3\"><li>One</li><li>Two</li></ol>"))
        for forbidden in ["resource.invalid", "script", "onclick", "Papyrus", "iframe", "Hidden", "<img", "<style"] {
            #expect(!fragment.contains(forbidden))
        }
    }

    @Test func htmlEscapesQuotedLinkAndRejectsExecutableSchemes() {
        let fragment = HTMLPasteSanitizer.sanitize("<a href='javascript:bad()'>Unsafe</a><a href='https://example.invalid/\"x'>Safe</a><b title='>'>Tail</b>")
        #expect(!fragment.contains("javascript"))
        #expect(fragment.contains("Unsafe"))
        #expect(fragment.contains("&quot;x"))
        #expect(fragment.contains("<b>Tail</b>"))
    }

    /// The lines a paste gives, as the sticky shows them.
    private func pastedLines(_ html: String) throws -> [String] {
        let text = try RTFCodec.decodePastedHTML(html).string
        #expect(!text.contains("\n\n"))
        return text.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
    }

    @Test func aPastedTableKeepsItsRowsAndCells() throws {
        let html = "<table><tr><th>Name</th><th>Age</th></tr><tr><td>Alice</td><td>30</td></tr><tr><td>Bob</td><td>25</td></tr></table>"
        #expect(try pastedLines(html) == ["Name\tAge", "Alice\t30", "Bob\t25"])
        // A browser's copy has line breaks and indents between the parts of a table.
        let spaced = "<table>\n  <tbody>\n    <tr>\n      <td>Alice</td>\n      <td>30</td>\n    </tr>\n  </tbody>\n</table>"
        #expect(try pastedLines(spaced) == ["Alice\t30"])
        let fragment = HTMLPasteSanitizer.sanitize("<table border=1 style='color:red'><tr onclick='bad()'><td>A</td></tr></table>")
        for forbidden in ["<table", "<tr", "<td", "border", "color:red", "onclick"] { #expect(!fragment.contains(forbidden)) }
    }

    @Test func pastedHeadingsAndRulesEndTheirLines() throws {
        #expect(try pastedLines("<h1>A</h1><h2>B</h2>") == ["A", "B"])
        #expect(try pastedLines("<section><header>Top</header><article>Body</article><footer>End</footer></section>") == ["Top", "Body", "End"])
        #expect(try pastedLines("<dl><dt>Term</dt><dd>Meaning</dd></dl>") == ["Term", "Meaning"])
        #expect(try pastedLines("A<hr>B") == ["A", "B"])
        #expect(try pastedLines("<p>A</p><hr><p>B</p>") == ["A", "B"])
        let fragment = HTMLPasteSanitizer.sanitize("<h1 id='x' style='font-size:40px'>A</h1><hr class='rule'>")
        for forbidden in ["<h1", "<hr", "id=", "font-size", "rule"] { #expect(!fragment.contains(forbidden)) }
    }

    @Test func paragraphsBoldAndLinksPasteAsBefore() {
        let html = "<p>Hello <b>bold</b> <a href=\"https://example.invalid/x\">link</a></p>"
        #expect(HTMLPasteSanitizer.sanitize(html) == html)
    }

    @Test func draftSurvivesFailedFlushAndKeepsMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = FileLayout(applicationSupport: root, development: true)
        let store = try NoteStore(layout: layout)
        let original = try store.create(text: "Original", color: .lilac)
        let autosaver = Autosaver(store: store)
        let drafts = NoteDrafts(store: store, autosaver: autosaver)
        let changed = try RTFCodec.encode(NSAttributedString(string: "Newest العربية"))
        try drafts.update(id: original.id, rtfData: changed)
        let backup = layout.rtf(original.id).appendingPathExtension("held")
        try FileManager.default.moveItem(at: layout.rtf(original.id), to: backup)
        try FileManager.default.createDirectory(at: layout.rtf(original.id), withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try drafts.flush() }
        #expect(drafts.note(original.id)?.plainText == "Newest العربية")
        #expect(store.notes[original.id]?.plainText == "Original")
        try FileManager.default.removeItem(at: layout.rtf(original.id))
        try FileManager.default.moveItem(at: backup, to: layout.rtf(original.id))
        try drafts.flush()
        let reopened = try NoteStore(layout: layout)
        try reopened.load()
        #expect(reopened.notes[original.id]?.plainText == "Newest العربية")
        #expect(reopened.notes[original.id]?.details.color == original.details.color)
        #expect(reopened.notes[original.id]?.details.rank == original.details.rank)
        #expect(reopened.notes[original.id]?.details.lean == original.details.lean)
    }
}
