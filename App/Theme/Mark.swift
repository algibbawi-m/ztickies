import AppKit

/// The Ztickies mark: a sticky note with a bold Z cut out of it (owner, Nov 17). It is the menu bar icon, and
/// its Z is the letter on the app icon.
///
/// Plain Core Graphics with no app state; `scripts/icon.swift` compiles this same file to draw the app icon's
/// pictures and the preview sheet. It belongs to no actor: the system may ask for the menu bar picture from
/// any thread.
nonisolated enum Mark {
    static let box: CGFloat = 18

    // MARK: The note mark

    /// The note: 13 units square in the 18-unit box. A filled shape reads larger than a line drawing, so it is
    /// smaller than the 15 units the system's line icons stand.
    private static let note = CGRect(x: 2.5, y: 2.5, width: 13, height: 13)
    private static let noteCorner: CGFloat = 2.6
    /// The bottom right corner is cut off: the peeled corner that says "sticky note" and not "app tile".
    /// A drawn flap would not fit beside the Z at this size.
    private static let notePeel: CGFloat = 4
    /// The Z: its box, the thickness of its bars, and the width of the diagonal where it meets a bar.
    /// It sits a little up and left of the middle, away from the cut corner.
    private static let letter = CGRect(x: 5.4, y: 5.8, width: 6.6, height: 7.3)
    private static let letterBar: CGFloat = 1.9
    private static let letterSlant: CGFloat = 2.5

    /// A bold Z as one outline: two bars and the diagonal between them.
    static func letterZ(in box: CGRect, bar: CGFloat, slant: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: [
            CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY - bar),
            CGPoint(x: box.minX + slant, y: box.minY + bar), CGPoint(x: box.maxX, y: box.minY + bar),
            CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.minX, y: box.minY + bar),
            CGPoint(x: box.maxX - slant, y: box.maxY - bar), CGPoint(x: box.minX, y: box.maxY - bar)
        ])
        path.closeSubpath()
        return path
    }

    /// Draws the note mark into the 18 x 18 box at the origin of `c` (y up): the note filled with `color`,
    /// the Z left clear so the menu bar shows through it.
    static func drawNote(in c: CGContext, color: CGColor) {
        c.saveGState()
        defer { c.restoreGState() }
        let r = note
        let paper = CGMutablePath()
        paper.move(to: CGPoint(x: r.minX + noteCorner, y: r.maxY))
        paper.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: noteCorner)
        paper.addLine(to: CGPoint(x: r.maxX, y: r.minY + notePeel))
        paper.addLine(to: CGPoint(x: r.maxX - notePeel, y: r.minY))
        paper.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: noteCorner)
        paper.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: noteCorner)
        paper.closeSubpath()
        c.setFillColor(color)
        c.addPath(paper)
        c.addPath(letterZ(in: letter, bar: letterBar, slant: letterSlant))
        c.fillPath(using: .evenOdd)
    }

    /// The note mark for a screen with one pixel to the point, where slanted edges only smear: every edge on
    /// a pixel, in an 18 x 18 pixel box. The Z's diagonal is four steps of two pixels.
    static func drawNoteCoarse(in c: CGContext, color: CGColor) {
        c.saveGState()
        defer { c.restoreGState() }
        c.setFillColor(color)
        // The paper, row by row from the bottom: (row, first column, one past the last column).
        // Three corners lose one pixel; the bottom right corner is cut in four steps, so the cut still reads
        // as a cut beside them.
        let rows: [(CGFloat, CGFloat, CGFloat)] = [
            (2, 3, 11), (3, 2, 12), (4, 2, 13), (5, 2, 14), (6, 2, 15), (7, 2, 15), (8, 2, 15), (9, 2, 15),
            (10, 2, 15), (11, 2, 15), (12, 2, 15), (13, 2, 15), (14, 3, 14)
        ]
        var paper = [CGRect]()
        for (y, from, to) in rows { paper.append(CGRect(x: from, y: y, width: to - from, height: 1)) }
        // The Z, left clear: two bars of two pixels and the steps between them.
        let letter: [CGRect] = [
            CGRect(x: 5, y: 11, width: 7, height: 2), CGRect(x: 5, y: 5, width: 7, height: 2),
            CGRect(x: 9, y: 10, width: 2, height: 1), CGRect(x: 8, y: 9, width: 2, height: 1),
            CGRect(x: 7, y: 8, width: 2, height: 1), CGRect(x: 6, y: 7, width: 2, height: 1)
        ]
        let shape = CGMutablePath()
        shape.addRects(paper)
        c.addPath(shape)
        c.clip()
        let cut = CGMutablePath()
        cut.addRect(CGRect(x: 0, y: 0, width: box, height: box))
        cut.addRects(letter)
        c.addPath(cut)
        c.fillPath(using: .evenOdd)
    }

    /// The menu bar icon: the note mark as a template image, so the system colours it for a light or dark
    /// menu bar.
    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: box, height: box), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let black = CGColor(gray: 0, alpha: 1)
            if c.ctm.a.magnitude < 1.5 {
                drawNoteCoarse(in: c, color: black)
            } else {
                drawNote(in: c, color: black)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
