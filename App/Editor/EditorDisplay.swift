import AppKit
import ZtickiesCore

extension NSAttributedString.Key {
    /// Display only: this character is a checkbox, drawn as the circle in the value (a `BoxMark`).
    nonisolated static let stickyBox = NSAttributedString.Key("ZtickiesBox")
    /// Display only: this run is a tag, drawn on the capsule in the value (a `TagCapsule`).
    nonisolated static let stickyTag = NSAttributedString.Key("ZtickiesTag")
}

/// The circle a checkbox is drawn as, already in its ink.
nonisolated final class BoxMark: NSObject, @unchecked Sendable {
    let image: NSImage
    /// How far the picture reaches under the text's baseline.
    let below: CGFloat
    init(image: NSImage, below: CGFloat) { self.image = image; self.below = below }
}

nonisolated final class TagCapsule: NSObject, @unchecked Sendable {
    let fill: CGColor
    let reach: CGFloat
    init(fill: CGColor, reach: CGFloat) { self.fill = fill; self.reach = reach }
}

/// How the editor shows a sticky's text, where that differs from how it is stored (DESIGN.md 8.3): the first
/// line semibold, a checkbox as a circle, a ticked line struck through, a tag in a capsule.
/// Nothing here is saved. The stored text keeps its plain characters, so it reads the same in any app.
@MainActor
enum EditorDisplay {
    private static var marks: [String: BoxMark] = [:]

    /// One paragraph as shown, or nil when it is shown as stored. `paragraph` may end in its line break.
    /// `numberColumn`: for a numbered line, where its list's words start (`Theme.numberColumn`).
    static func shown(_ paragraph: NSAttributedString, isTitle: Bool, dark: Bool,
                      numberColumn: CGFloat? = nil) -> NSAttributedString? {
        let string = paragraph.string as NSString
        guard string.length > 0 else { return nil }
        var contentsEnd = 0
        string.getParagraphStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: 0, length: 0))
        let contents = NSRange(location: 0, length: contentsEnd)
        let prefix = ListRules.prefix(in: string, paragraph: contents)
        let box = prefix?.marker.kind == .checkbox
        let numbered = prefix?.marker.kind == .number && numberColumn != nil
        let tags: [NSRange] = string.range(of: "#").location == NSNotFound ? [] : {
            let words = string.substring(with: contents)
            return TagParser.ranges(in: words).map { NSRange($0, in: words) }
        }()
        guard contents.length > 0, isTitle || box || numbered || !tags.isEmpty else { return nil }

        let shown = NSMutableAttributedString(attributedString: paragraph)
        let ink = Theme.editorInk(dark: dark)
        if isTitle { setFonts(in: shown, from: paragraph, range: contents, size: Theme.editorFont, weight: .semibold, bold: .heavy) }
        for tag in tags {
            setFonts(in: shown, from: paragraph, range: tag, size: Theme.editorFont * Theme.tagScale, weight: .medium, bold: .medium)
            shown.addAttribute(.stickyTag, value: TagCapsule(fill: ink.withAlphaComponent(Theme.tagFill).cgColor, reach: Theme.tagReach),
                               range: tag)
        }
        if numbered, let prefix, let numberColumn {
            // A number is as wide as its digits, so "1." is narrower than "2." and "10.". The space after it
            // makes up the difference to the list's column, and wrapped lines hang at that column too. The
            // stored text and its indent stay as they are, so the file reads the same in any app.
            let font = shown.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? NSFont.systemFont(ofSize: Theme.editorFont)
            // Measured in the line's own direction: in a right-to-left line the dot and the space are set
            // differently, and "7. " came out 1.6 pt wider than in a left-to-right one (Core Text, at 15 pt).
            let direction = NSMutableParagraphStyle()
            direction.baseWritingDirection = TextDirection.isRightToLeft(string.substring(with: contents)) ? .rightToLeft : .leftToRight
            let marker = NSAttributedString(string: prefix.marker.text, attributes: [.font: font, .paragraphStyle: direction])
            let natural = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(marker), nil, nil, nil)
            shown.addAttribute(.kern, value: numberColumn - natural, range: NSRange(location: prefix.length - 1, length: 1))
            let stored = shown.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
                ?? Theme.editorAttributes(dark: dark)[.paragraphStyle] as! NSParagraphStyle
            let style = stored.mutableCopy() as! NSMutableParagraphStyle
            style.headIndent = numberColumn
            shown.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: shown.length))
        }
        if box, let prefix {
            // The circle is wider than the character it stands for. The space after it makes up the difference,
            // so the words start where a wrapped line does.
            let font = shown.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? NSFont.systemFont(ofSize: Theme.editorFont)
            let natural = (prefix.marker.text as NSString).size(withAttributes: [.font: font]).width
            let column = Theme.markerWidth(prefix.marker, size: Theme.editorFont)
            shown.addAttribute(.kern, value: column - natural, range: NSRange(location: prefix.length - 1, length: 1))
            shown.addAttributes([.foregroundColor: NSColor.clear,
                                 .stickyBox: mark(ticked: prefix.marker == .checked, dark: dark)],
                                range: NSRange(location: 0, length: 1))
            if prefix.marker == .checked, contents.length > prefix.length {
                shown.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                     .foregroundColor: ink.withAlphaComponent(Theme.tickedInk)],
                                    range: NSRange(location: prefix.length, length: contents.length - prefix.length))
            }
        }
        return shown
    }

    /// The whole text as shown: what a height must be measured from.
    static func shown(_ text: NSAttributedString, dark: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        let string = text.string as NSString
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            if let paragraph = shown(text.attributedSubstring(from: range), isTitle: range.location == 0, dark: dark,
                                     numberColumn: numberColumn(in: string, paragraph: range)) {
                result.replaceCharacters(in: range, with: paragraph)
            }
            location = NSMaxRange(range)
        }
        return result
    }

    /// Where the words of the numbered line `paragraph` start: its list's column. Nil for any other line.
    static func numberColumn(in text: NSString, paragraph: NSRange) -> CGFloat? {
        ListRules.numberRun(in: text, paragraph: paragraph).map { Theme.numberColumn($0.numbers, size: Theme.editorFont) }
    }

    private static func setFonts(in shown: NSMutableAttributedString, from stored: NSAttributedString, range: NSRange,
                                 size: CGFloat, weight: NSFont.Weight, bold: NSFont.Weight) {
        stored.enumerateAttribute(.font, in: range) { value, run, _ in
            let traits = (value as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
            let base = NSFont.systemFont(ofSize: size, weight: traits.contains(.boldFontMask) ? bold : weight)
            shown.addAttribute(.font, value: traits.contains(.italicFontMask)
                                   ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base, range: run)
        }
    }

    private static func mark(ticked: Bool, dark: Bool) -> BoxMark {
        let key = "\(ticked) \(dark) \(Theme.editorFont)"
        if let known = marks[key] { return known }
        let color = Theme.editorInk(dark: dark).withAlphaComponent(Theme.checkGlyphInk)
        let configuration = NSImage.SymbolConfiguration(pointSize: Theme.editorFont * Theme.checkGlyphScale, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: ticked ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { return BoxMark(image: NSImage(), below: 0) }
        // The symbol is a stencil; fill it with the ink at three times its size so it stays sharp on any screen.
        let size = symbol.size, scale = 3
        let bounds = NSRect(origin: .zero, size: size)
        let image = NSImage(size: size)
        if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width)) * scale,
                                         pixelsHigh: Int(ceil(size.height)) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            bitmap.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            symbol.draw(in: bounds)
            color.set()
            bounds.fill(using: .sourceIn)
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(bitmap)
        }
        let mark = BoxMark(image: image, below: symbol.alignmentRect.minY)
        marks[key] = mark
        return mark
    }
}

extension EditorTextView: @preconcurrency NSTextContentStorageDelegate {
    func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let text = storage.textStorage, NSMaxRange(range) <= text.length else { return nil }
        return EditorDisplay.shown(text.attributedSubstring(from: range), isTitle: range.location == 0, dark: dark,
                                   numberColumn: EditorDisplay.numberColumn(in: text.mutableString, paragraph: range))
            .map(NSTextParagraph.init(attributedString:))
    }

    /// A numbered list's words start at its widest number's column. An edit that changes the widest number
    /// (typing a tenth line, taking one away, splitting or joining two lists) moves the words of lines it did
    /// not touch, so those lines are shown again. Only a list whose shown column is out of date is touched.
    func refreshNumberColumns() {
        guard !hasMarkedText(), let storage = textStorage, let content = textContentStorage, storage.length > 0 else { return }
        let text = storage.mutableString
        let at = text.paragraphRange(for: NSRange(location: min(lastEditLocation, text.length), length: 0))
        // The edited line and the lines on either side of it: an edit can end one list or join two.
        var lines = [at]
        if at.location > 0 { lines.append(text.paragraphRange(for: NSRange(location: at.location - 1, length: 0))) }
        if NSMaxRange(at) < text.length { lines.append(text.paragraphRange(for: NSRange(location: NSMaxRange(at), length: 0))) }
        var stale: [NSRange] = []
        for line in lines {
            guard let run = ListRules.numberRun(in: text, paragraph: line),
                  !stale.contains(where: { NSEqualRanges($0, run.range) }),
                  let start = content.location(content.documentRange.location, offsetBy: run.range.location),
                  let end = content.location(start, offsetBy: run.range.length),
                  let range = NSTextRange(location: start, end: end) else { continue }
            let column = Theme.numberColumn(run.numbers, size: Theme.editorFont)
            let shown = content.textElements(for: range).compactMap { ($0 as? NSTextParagraph)?.attributedString }
            if shown.contains(where: { ($0.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.headIndent != column }) {
                stale.append(run.range)
            }
        }
        guard !stale.isEmpty else { return }
        // Nothing in the text changes: the display makes those lines again (`textParagraphWith` above).
        storage.beginEditing()
        for range in stale { storage.edited(.editedAttributes, range: range, changeInLength: 0) }
        storage.endEditing()
    }
}

extension EditorTextView: @preconcurrency NSTextLayoutManagerDelegate {
    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                           in element: NSTextElement) -> NSTextLayoutFragment {
        guard let range = element.elementRange else { return NSTextLayoutFragment(textElement: element, range: nil) }
        if let text = (element as? NSTextParagraph)?.attributedString, StickyFragment.draws(text) {
            return StickyFragment(textElement: element, range: range)
        }
        return NSTextLayoutFragment(textElement: element, range: range)
    }

    /// The first line is the title. When an edit makes another line the first, or stops one being it,
    /// lay the top two lines out again so each shows its own weight.
    func refreshTitle(afterEditAt location: Int) {
        guard let manager = textLayoutManager, let content = manager.textContentManager else { return }
        let string = self.string as NSString
        guard string.length > 0 else { return }
        let first = string.paragraphRange(for: NSRange(location: 0, length: 0))
        let second = NSMaxRange(first) < string.length ? string.paragraphRange(for: NSRange(location: NSMaxRange(first), length: 0)) : first
        let start = content.documentRange.location
        guard location <= NSMaxRange(second),
              let end = content.location(start, offsetBy: NSMaxRange(second)),
              let range = NSTextRange(location: start, end: end) else { return }
        manager.invalidateLayout(for: range)
    }
}

/// A paragraph that draws its tags' capsules under the text and its checkbox's circle over it.
nonisolated final class StickyFragment: NSTextLayoutFragment {
    static func draws(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, stop in
            if attributes[.stickyBox] != nil || attributes[.stickyTag] != nil { found = true; stop.pointee = true }
        }
        return found
    }

    override var renderingSurfaceBounds: CGRect { super.renderingSurfaceBounds.insetBy(dx: -6, dy: -2) }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0 else {
            return super.draw(at: point, in: context)
        }
        text.enumerateAttribute(.stickyTag, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let capsule = value as? TagCapsule,
                  let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            for line in textLineFragments {
                let part = NSIntersectionRange(line.characterRange, range)
                guard part.length > 0 else { continue }
                let from = line.locationForCharacter(at: part.location).x
                var to = line.locationForCharacter(at: NSMaxRange(part)).x
                if NSMaxRange(part) >= NSMaxRange(line.characterRange) || to == from { to = max(to, line.typographicBounds.width) }
                let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y
                let rect = CGRect(x: point.x + line.typographicBounds.minX + min(from, to), y: baseline - font.ascender,
                                  width: abs(to - from), height: font.ascender - font.descender)
                    .insetBy(dx: -capsule.reach, dy: -0.5)
                context.setFillColor(capsule.fill)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
                context.fillPath()
            }
        }
        super.draw(at: point, in: context)
        guard let mark = text.attribute(.stickyBox, at: 0, effectiveRange: nil) as? BoxMark,
              let line = textLineFragments.first else { return }
        let start = line.locationForCharacter(at: 0).x
        // In a right-to-left line the checkbox's character runs leftwards from its place.
        let leftwards = text.length > 1 && line.locationForCharacter(at: 1).x < start
        let size = mark.image.size
        let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y
        let rect = CGRect(x: point.x + line.typographicBounds.minX + start - (leftwards ? size.width : 0),
                          y: baseline - (size.height - mark.below), width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        mark.image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
}
