// Makes the app icon's pictures. The icon is drawn here, with no picture file behind it.
// Run through scripts/icon.sh. With "--preview <file.png>" it writes one sheet to look at and changes nothing else.
import AppKit

@main
enum IconMaker {
    // The owner's brief (Nov 25): the open board, made simple. Three stickies fanned out like dealt cards on a
    // tile of frosted glass, in the Mac's icon shape. It must read at 16, 32 and 128 pixels. The top sticky
    // carries a quiet Z, his later choice of the same day.
    // The papers are Rose, Mint and Butter (DESIGN.md 8.2), each a little deeper than on the board, so three
    // colours still show when the whole icon is 16 pixels wide.
    struct Paper { let top, bottom, edge: CGColor }
    static let rose = Paper(top: rgb(0xFFC2CE), bottom: rgb(0xF79AB0), edge: rgb(0xC9627C))
    static let mint = Paper(top: rgb(0xC2F0D6), bottom: rgb(0x86D9AE), edge: rgb(0x4FA67A))
    static let butter = Paper(top: rgb(0xFFEE9C), bottom: rgb(0xF9CC45), edge: rgb(0xC9972A))
    static let ink = rgb(0x4A3A12)
    // The glass: the board's cool tint, light at the top middle, where every sticky comes from.
    static let glassTop = rgb(0xE6EEFA), glassBottom = rgb(0xA9BBDB), glassEdge = rgb(0x6C82AC)
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func context(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func gradient(_ from: CGColor, _ to: CGColor) -> CGGradient {
        CGGradient(colorsSpace: space, colors: [from, to] as CFArray, locations: [0, 1])!
    }

    /// The app icon at one size. Apple's grid: a 824-point rounded square in a 1024-point canvas, with a soft shadow.
    static func appIcon(_ pixels: Int) -> CGImage {
        let c = context(pixels, pixels)
        let unit = CGFloat(pixels) / 1024
        c.scaleBy(x: unit, y: unit)
        // Small sizes get a heavier, flatter drawing, as a type face does: larger papers, no Z.
        let small = pixels <= 64, tiny = pixels <= 32
        tile(in: c, unit: unit, tiny: tiny)

        // The fan: three papers that turn about one point under the tile's middle, as cards do in a hand. Rose
        // and Mint lean out to the sides; Butter, the first paper's colour, stands upright on top with the Z.
        // At 16 and 32 pixels Butter's edges fall on whole pixels, so it stays a square and not a smudge.
        let side: CGFloat = tiny ? 384 : small ? 344 : 330
        let reach: CGFloat = tiny ? 250 : 304, spread: CGFloat = tiny ? 28 : 26
        let pivot = CGPoint(x: 512, y: tiny ? 512 - reach : 236)
        for (paper, turn, letter) in [(rose, spread, false), (mint, -spread, false), (butter, 0, !small)] {
            let angle = turn * .pi / 180
            c.saveGState()
            c.translateBy(x: pivot.x - reach * sin(angle), y: pivot.y + reach * cos(angle))
            c.rotate(by: angle)
            sticky(paper, side: side, in: c, unit: unit, small: small, tiny: tiny, letter: letter)
            c.restoreGState()
        }
        return c.makeImage()!
    }

    /// One paper, centred on the origin: a soft shadow, a wash that is lighter at the top, and a fine edge of its
    /// own colour, so two papers that overlap stay two.
    static func sticky(_ paper: Paper, side: CGFloat, in c: CGContext, unit: CGFloat, small: Bool, tiny: Bool, letter: Bool) {
        let box = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
        let shape = CGPath(roundedRect: box, cornerWidth: side * 0.13, cornerHeight: side * 0.13, transform: nil)
        c.saveGState()
        // A shadow is measured in the picture's own pixels: at 16 pixels it is half a pixel, not a blur.
        c.setShadow(offset: CGSize(width: 0, height: -max(0.5, 12 * unit)), blur: max(0.8, 26 * unit),
                    color: CGColor(gray: 0, alpha: tiny ? 0.20 : small ? 0.32 : 0.26))
        c.addPath(shape); c.setFillColor(paper.bottom); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(shape); c.clip()
        c.drawLinearGradient(gradient(paper.top, paper.bottom), start: CGPoint(x: 0, y: box.maxY),
                             end: CGPoint(x: 0, y: box.minY), options: [])
        // The edge is drawn inside the clip, so only its inner half shows and the paper keeps its size.
        c.addPath(shape); c.setStrokeColor(paper.edge.copy(alpha: small ? 0.55 : 0.38)!)
        c.setLineWidth(small ? max(10, 0.9 / unit) : 6); c.strokePath()
        if letter {
            // A quiet Z, written in three strokes of the paper's own ink (owner, Nov 25: he first asked for no
            // letters, then chose this from two sheets). From 128 pixels up; smaller, a Z is only a smudge.
            c.setStrokeColor(ink.copy(alpha: 0.34)!); c.setLineWidth(side * 0.075); c.setLineCap(.round); c.setLineJoin(.round)
            let left = box.minX + side * 0.27, right = box.maxX - side * 0.27
            let top = box.maxY - side * 0.27, bottom = box.minY + side * 0.27
            c.move(to: CGPoint(x: left, y: top)); c.addLine(to: CGPoint(x: right, y: top))
            c.addLine(to: CGPoint(x: left, y: bottom)); c.addLine(to: CGPoint(x: right, y: bottom))
            c.strokePath()
        }
        c.restoreGState()
    }

    /// The tile: frosted glass. Soft colour shows through it, as a desktop does through the board, and the top
    /// edge catches the light.
    static func tile(in c: CGContext, unit: CGFloat, tiny: Bool) {
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 20 * unit, color: CGColor(gray: 0, alpha: 0.30))
        c.addPath(shape); c.setFillColor(glassBottom); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(shape); c.clip()
        c.drawLinearGradient(gradient(glassTop, glassBottom), start: CGPoint(x: 512, y: tile.maxY),
                             end: CGPoint(x: 512, y: tile.minY), options: [])
        // What is behind the glass, blurred to nothing but colour: lilac low on the right, aqua low on the left.
        for (centre, colour, radius) in [(CGPoint(x: 880, y: 150), rgb(0xB7A4F2, 0.42), CGFloat(560)),
                                         (CGPoint(x: 130, y: 190), rgb(0x86D2EA, 0.36), 470)] {
            c.drawRadialGradient(gradient(colour, colour.copy(alpha: 0)!), startCenter: centre, startRadius: 0,
                                 endCenter: centre, endRadius: radius, options: [])
        }
        let light = CGPoint(x: 512, y: tile.maxY + 60)
        c.drawRadialGradient(gradient(rgb(0xFFFFFF, 0.62), rgb(0xFFFFFF, 0)), startCenter: light, startRadius: 0,
                             endCenter: light, endRadius: 620, options: [])
        if tiny {
            // At 16 and 32 pixels the tile sits on white lists and light Docks: a fine edge keeps its shape.
            c.addPath(shape); c.setStrokeColor(glassEdge.copy(alpha: 0.55)!); c.setLineWidth(1.4 / unit); c.strokePath()
        } else {
            // A rim of light on the upper edge, fading down.
            c.addPath(CGPath(roundedRect: tile.insetBy(dx: 3, dy: 3), cornerWidth: 182, cornerHeight: 182, transform: nil))
            c.setLineWidth(6); c.replacePathWithStrokedPath(); c.clip()
            c.drawLinearGradient(gradient(rgb(0xFFFFFF, 0.95), rgb(0xFFFFFF, 0.10)), start: CGPoint(x: 512, y: tile.maxY),
                                 end: CGPoint(x: 512, y: tile.midY), options: [.drawsAfterEndLocation])
        }
        c.restoreGState()
    }

    static func write(_ image: CGImage, _ url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: image)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    /// The sheet to judge the icon by: large; then 128, 32 and 16 pixels at true size on a light and a dark
    /// ground; then 32 and 16 magnified, pixel for pixel.
    static func preview() -> CGImage {
        let width = 1800, height = 1000
        let c = context(width, height)
        c.setFillColor(rgb(0x8A8A8E)); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        func label(_ words: String, _ x: CGFloat, _ y: CGFloat, dark: Bool = true) {
            let colour: NSColor = dark ? NSColor(white: 1, alpha: 0.9) : NSColor(white: 0, alpha: 0.75)
            (words as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 22, weight: .medium),
                                                                              .foregroundColor: colour])
        }
        c.draw(appIcon(1024), in: CGRect(x: 30, y: 130, width: 760, height: 760))
        label("Large", 60, 70)
        // True size, on the two grounds an icon meets: a light window and a dark Dock.
        for (row, ground) in [rgb(0xF4F4F6), rgb(0x232326)].enumerated() {
            let panel = CGRect(x: 840, y: row == 0 ? 720 : 500, width: 920, height: 190)
            c.setFillColor(ground); c.fill(panel)
            var x = panel.minX + 50
            for size in [128, 32, 16] {
                c.interpolationQuality = .none
                c.draw(appIcon(size), in: CGRect(x: x, y: panel.midY - CGFloat(size) / 2, width: CGFloat(size), height: CGFloat(size)))
                x += CGFloat(size) + 60
            }
            // The same three as a Retina screen draws them: twice the pixels in the same space.
            x += 120
            for size in [128, 32, 16] {
                c.interpolationQuality = .high
                c.draw(appIcon(size * 2), in: CGRect(x: x, y: panel.midY - CGFloat(size) / 2, width: CGFloat(size), height: CGFloat(size)))
                x += CGFloat(size) + 60
            }
        }
        label("True size: 128, 32, 16 pixels", 840, 925)
        label("The same on a Retina screen", 1326, 925)
        // Magnified, each pixel a square: what the 32 and the 16 are made of.
        c.interpolationQuality = .none
        c.draw(appIcon(32), in: CGRect(x: 860, y: 110, width: 320, height: 320))
        c.draw(appIcon(16), in: CGRect(x: 1240, y: 110, width: 320, height: 320))
        label("32 pixels, 10 times", 860, 60)
        label("16 pixels, 20 times", 1240, 60)
        NSGraphicsContext.current = nil
        return c.makeImage()!
    }

    static func main() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == "--preview" {
            try write(preview(), URL(fileURLWithPath: arguments[2]))
            return
        }
        guard arguments.count == 2 else { fatalError("usage: icon <AppIcon.appiconset folder> | --preview <file.png>") }
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var entries: [String] = []
        for (points, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
            for scale in scales {
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                try write(appIcon(points * scale), folder.appendingPathComponent(name))
                entries.append("    { \"filename\" : \"\(name)\", \"idiom\" : \"mac\", \"scale\" : \"\(scale)x\", \"size\" : \"\(points)x\(points)\" }")
            }
        }
        let contents = "{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
        try contents.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    }
}
