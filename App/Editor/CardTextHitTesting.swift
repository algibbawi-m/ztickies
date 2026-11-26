import AppKit
import ZtickiesCore

/// Resolves a click before the preview reflows into Focus. No second text view is mounted.
/// It lays the text out the way a card draws it (StickyText): same size, same line height, list lines hung
/// under their marker. Bold words and tags are a little wider or narrower on the card; a click still lands
/// in the word it was aimed at.
@MainActor
enum CardTextHitTesting {
    static func insertionIndex(text: String, side: CGFloat, fraction: CGPoint) -> Int {
        guard !text.isEmpty else { return 0 }
        let padding = Theme.cardPadding(side: side)
        let size = Theme.cardPreviewFont
        let font = NSFont.systemFont(ofSize: size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .natural
        paragraph.baseWritingDirection = .natural
        paragraph.lineSpacing = Theme.lineExtra(size: size, lineHeight: size * Theme.editorLineHeight)
        let storage = NSTextStorage(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
        let source = text as NSString
        let newline = source.range(of: "\n")
        let titleLength = newline.location == NSNotFound ? source.length : newline.location
        if titleLength > 0 {
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .semibold),
                                 range: NSRange(location: 0, length: titleLength))
        }
        var location = 0
        while location < source.length {
            let range = source.paragraphRange(for: NSRange(location: location, length: 0))
            if let prefix = ListRules.prefix(in: source, paragraph: range) {
                let column = Theme.listColumn(prefix.marker, numbers: ListRules.numberRun(in: source, paragraph: range)?.numbers,
                                              size: size)
                let marker = NSRange(location: range.location, length: prefix.length)
                let hung = paragraph.mutableCopy() as! NSMutableParagraphStyle
                hung.headIndent = column
                storage.addAttribute(.paragraphStyle, value: hung, range: range)
                // The words start where the column ends, whatever the marker's own width.
                let natural = storage.attributedSubstring(from: marker).size().width
                storage.addAttribute(.kern, value: column - natural, range: NSRange(location: NSMaxRange(marker) - 1, length: 1))
            }
            location = NSMaxRange(range)
        }
        let container = NSTextContainer(size: CGSize(width: max(1, side - 2 * padding),
                                                     height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        let point = CGPoint(x: max(0, fraction.x * side - padding), y: max(0, fraction.y * side - padding))
        return min(source.length, layout.characterIndex(for: point, in: container,
                                                        fractionOfDistanceBetweenInsertionPoints: nil))
    }
}
