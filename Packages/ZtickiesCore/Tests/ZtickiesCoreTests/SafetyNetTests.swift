import AppKit
import Foundation
import Testing
@testable import ZtickiesCore

/// M12: daily backups and export.
@MainActor
struct SafetyNetTests {
    private let files = FileManager.default

    private func makeStore() throws -> NoteStore {
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
    }


    private func names(in folder: URL) -> [String] {
        ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // MARK: Backups

    @Test func aBackupCopiesTheNotesIntoADatedFolderOncePerDay() throws {
        let store = try makeStore()
        let note = try store.create(text: "Keep me safe")
        let backups = BackupManager(layout: store.layout)
        #expect(backups.status().count == 0)
        #expect(try backups.backUp(now: date(2026, 11, 13), calendar: calendar))
        let folder = store.layout.backups.appendingPathComponent("2026-11-13")
        let id = note.id.uuidString.lowercased()
        #expect(names(in: folder) == ["\(id).json", "\(id).rtf", "Boards"].sorted())
        #expect(try Data(contentsOf: folder.appendingPathComponent("\(id).rtf")) == note.rtfData)
        // Later the same day: nothing is copied again.
        try store.create(text: "Written after the backup")
        #expect(try !backups.backUp(now: date(2026, 11, 13, hour: 23), calendar: calendar))
        #expect(names(in: folder).count == 3)
        // The next day: a new folder.
        #expect(try backups.backUp(now: date(2026, 11, 14), calendar: calendar))
        #expect(names(in: store.layout.backups) == ["2026-11-13", "2026-11-14"])
        #expect(names(in: store.layout.backups.appendingPathComponent("2026-11-14")).count == 5)
        #expect(backups.status() == BackupManager.Status(latest: "2026-11-14", count: 2))
    }

    @Test func backUpNowReplacesTodaysCopy() throws {
        let store = try makeStore()
        try store.create(text: "First")
        let backups = BackupManager(layout: store.layout)
        try backups.backUp(now: date(2026, 11, 13), calendar: calendar)
        let second = try store.create(text: "Second")
        #expect(try backups.backUp(now: date(2026, 11, 13, hour: 15), force: true, calendar: calendar))
        let folder = store.layout.backups.appendingPathComponent("2026-11-13")
        #expect(names(in: folder).count == 5)
        #expect(names(in: folder).contains("\(second.id.uuidString.lowercased()).rtf"))
        #expect(names(in: store.layout.backups) == ["2026-11-13"])
    }

    @Test func onlyTheNewestSevenBackupsAreKept() throws {
        let store = try makeStore()
        try store.create(text: "Daily")
        let backups = BackupManager(layout: store.layout)
        for dayOfMonth in 1...9 { try backups.backUp(now: date(2026, 11, dayOfMonth), calendar: calendar) }
        #expect(names(in: store.layout.backups) == (3...9).map { String(format: "2026-11-%02d", $0) })
        #expect(backups.status() == BackupManager.Status(latest: "2026-11-09", count: 7))
    }

    @Test func aBackupTouchesOnlyItsOwnDatedFolders() throws {
        let store = try makeStore()
        try store.create(text: "Daily")
        let backups = BackupManager(layout: store.layout)
        try files.createDirectory(at: store.layout.backups.appendingPathComponent("My own copy"), withIntermediateDirectories: true)
        try Data("stray".utf8).write(to: store.layout.notes.appendingPathComponent("readme.txt"))
        for dayOfMonth in 1...9 { try backups.backUp(now: date(2026, 11, dayOfMonth), calendar: calendar) }
        // A folder the owner made is neither counted nor removed; a file that is not a sticky is not copied.
        #expect(names(in: store.layout.backups).contains("My own copy"))
        #expect(names(in: store.layout.backups).count == 8)
        #expect(names(in: store.layout.backups.appendingPathComponent("2026-11-09")).count == 3)
    }

    @Test func noStickiesMeansNoBackupSoGoodCopiesAreNotPushedOut() throws {
        let store = try makeStore()
        let note = try store.create(text: "The only one")
        let backups = BackupManager(layout: store.layout)
        for dayOfMonth in 1...7 { try backups.backUp(now: date(2026, 11, dayOfMonth), calendar: calendar) }
        try store.markDone(note.id, at: Date())
        try store.deleteDone(note.id)
        #expect(try !backups.backUp(now: date(2026, 11, 8), calendar: calendar))
        #expect(try !backups.backUp(now: date(2026, 11, 9), force: true, calendar: calendar))
        #expect(names(in: store.layout.backups) == (1...7).map { String(format: "2026-11-%02d", $0) })
    }

    /// The same calendar as `calendar` but a different reckoning, as a Mac set to that calendar would give.
    private func calendar(_ identifier: Calendar.Identifier) -> Calendar {
        var other = Calendar(identifier: identifier)
        other.timeZone = TimeZone(identifier: "UTC")!
        return other
    }

    @Test func theDayStampIsGregorianWhateverCalendarTheMacUses() {
        let instant = date(2026, 11, 13)
        for identifier: Calendar.Identifier in [.gregorian, .islamicUmmAlQura, .japanese, .persian, .buddhist] {
            #expect(DayStamp.string(for: instant, calendar: calendar(identifier)) == "2026-11-13")
        }
    }

    @Test func aNewDayOnAnotherCalendarKeepsItsBackupAndDropsTheOldest() throws {
        let store = try makeStore()
        try store.create(text: "Daily")
        let backups = BackupManager(layout: store.layout)
        for dayOfMonth in 1...7 { try backups.backUp(now: date(2026, 11, dayOfMonth), calendar: calendar) }
        #expect(try backups.backUp(now: date(2026, 11, 8), calendar: calendar(.islamicUmmAlQura)))
        #expect(names(in: store.layout.backups) == (2...8).map { String(format: "2026-11-%02d", $0) })
        #expect(backups.status() == BackupManager.Status(latest: "2026-11-08", count: 7))
    }

    // MARK: Markdown

    private func styled(_ parts: [(String, [NSAttributedString.Key: Any])]) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for (string, attributes) in parts { text.append(NSAttributedString(string: string, attributes: attributes)) }
        return text
    }

    private var bold: [NSAttributedString.Key: Any] { [.font: NSFont.boldSystemFont(ofSize: 15)] }
    private var italic: [NSAttributedString.Key: Any] {
        [.font: NSFontManager.shared.convert(NSFont.systemFont(ofSize: 15), toHaveTrait: .italicFontMask)]
    }

    @Test func checkboxesBulletsAndNumbersBecomeMarkdownLists() {
        let text = NSAttributedString(string: "Shopping\n☐ milk\n☑ eggs\n• apples\n• pears\n1. first\n2. second\nDone")
        #expect(MarkdownExporter.markdown(from: text) == """
        Shopping

        - [ ] milk
        - [x] eggs
        - apples
        - pears

        1. first
        2. second

        Done

        """)
    }

    @Test func boldItalicStrikeAndLinksBecomeMarkdown() {
        let text = styled([("Plain ", [:]), ("bold", bold), (" and ", [:]), ("slanted", italic), (" and ", [:]),
                           ("gone", [.strikethroughStyle: NSUnderlineStyle.single.rawValue]), (" and ", [:]),
                           ("a link", [.link: URL(string: "https://example.com/a")!])])
        #expect(MarkdownExporter.markdown(from: text)
                == "Plain **bold** and *slanted* and ~~gone~~ and [a link](https://example.com/a)\n")
    }

    @Test func spacesStayOutsideTheMarksAndOneStyleIsOneRun() {
        // Two runs with the same look (one is also underlined, which Markdown lacks) are one bold stretch.
        var underlinedBold = bold
        underlinedBold[.underlineStyle] = NSUnderlineStyle.single.rawValue
        let text = styled([("a", [:]), (" bold ", bold), ("text ", underlinedBold), ("b", [:])])
        #expect(MarkdownExporter.markdown(from: text) == "a **bold text** b\n")
    }

    @Test func charactersThatMarkdownWouldReadAsMarksAreEscaped() {
        let text = NSAttributedString(string: "2 * 3 * 4 [not a link] `tick` back\\slash\n# not a heading\n#work stays\n> not a quote\nsnake_case and _edge_")
        #expect(MarkdownExporter.markdown(from: text) == """
        2 \\* 3 \\* 4 \\[not a link\\] \\`tick\\` back\\\\slash

        \\# not a heading

        #work stays

        \\> not a quote

        snake_case and \\_edge\\_

        """)
    }

    @Test func emptyLinesDoNotPileUpAndAnEmptyStickyIsEmpty() {
        #expect(MarkdownExporter.markdown(from: NSAttributedString(string: "One\n\n\n\nTwo\n")) == "One\n\nTwo\n")
        #expect(MarkdownExporter.markdown(from: NSAttributedString(string: " \n")) == "")
    }

    // MARK: File names and export all

    @Test func aFileIsNamedAfterTheFirstLine() {
        #expect(ExportNames.name(for: "Shopping list\nmilk") == "Shopping list")
        #expect(ExportNames.name(for: "\n\n  ☐ Buy milk  \nmore") == "Buy milk")
        #expect(ExportNames.name(for: "a/b:c\\d") == "a-b-c-d")
        #expect(ExportNames.name(for: "...hidden") == "hidden")
        #expect(ExportNames.name(for: "   \n\t") == "Untitled")
        #expect(ExportNames.name(for: String(repeating: "x", count: 200)).count == 60)
    }

    @Test func joinedEmojiAndJoinedLettersKeepTheirPlaceInAFileName() {
        // A family is three people held by invisible joiners; Persian holds letters apart with one.
        #expect(ExportNames.name(for: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} trip") == "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} trip")
        #expect(ExportNames.name(for: "\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}") == "\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}")
        // A true control character, and a direction mark that stands alone, still become a space.
        #expect(ExportNames.name(for: "a\u{07}b") == "a b")
        #expect(ExportNames.name(for: "a\u{202E}b") == "a b")
    }

    @Test func aLongFirstLineOfWideCharactersStillMakesAFileName() throws {
        let family = "👨‍👩‍👧‍👦"
        let flag = "🇸🇦"
        let vowelled = "بَّ"
        #expect(family.utf8.count == 25 && flag.utf8.count == 8 && vowelled.utf8.count == 6)
        for (piece, line) in [(family, String(repeating: family, count: 60)), (flag, String(repeating: flag, count: 60)),
                              (vowelled, String(repeating: vowelled, count: 60))] {
            let name = ExportNames.name(for: line)
            for format in [ExportFormat.markdown, .rtf] {
                let file = "\(name).\(format.fileExtension)"
                #expect(file.utf8.count <= 255)
                #expect(file.hasSuffix(".\(format.fileExtension)"))
                #expect(String(data: Data(file.utf8), encoding: .utf8) == file)
            }
            // Whole characters only: a cut inside one would leave a broken one. (The family emoji is
            // turned into spaces by the control-character rule, so its name is "Untitled".)
            if piece != family { #expect(!name.isEmpty && name == String(repeating: piece, count: name.count)) }
        }
        // An ordinary title is left as it was.
        #expect(ExportNames.name(for: "Shopping list\nmilk") == "Shopping list")

        // Export all, with two stickies of one long line: the second gets " 2" and still fits.
        let store = try makeStore()
        try store.create(text: String(repeating: flag, count: 60))
        try store.create(text: String(repeating: flag, count: 60))
        let target = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: target) }
        let folder = try NoteExporter.exportAll(store.orderedNotes, into: target, now: date(2026, 11, 13), calendar: calendar)
        let exported = names(in: folder)
        #expect(exported.count == 2)
        #expect(exported.contains { $0.hasSuffix(" 2.md") })
        for file in exported { #expect(file.utf8.count <= 255 && file.hasSuffix(".md")) }
    }

    @Test func twoStickiesWithOneFirstLineGetNumberedNames() {
        var taken = Set<String>()
        #expect(ExportNames.unique("Ideas", taken: &taken) == "Ideas")
        #expect(ExportNames.unique("ideas", taken: &taken) == "ideas 2")
        #expect(ExportNames.unique("Ideas", taken: &taken) == "Ideas 3")
    }

    @Test func oneStickyExportsAsMarkdownOrAsRichTextWithoutItsInk() throws {
        let store = try makeStore()
        let paleInk = NSColor(srgbRed: 0.95, green: 0.94, blue: 0.9, alpha: 1)
        var boldPale = bold
        boldPale[.foregroundColor] = paleInk
        let written = styled([("Bold", boldPale), (" then plain\n☑ done", [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: paleInk])])
        let id = UUID()
        let note = try Note(id: id, rtfData: RTFCodec.encode(written),
                            details: NoteDetails(id: id, created: Date(), rank: try FractionalRank.between(nil, nil)))
        try store.save(note)
        let markdown = try NoteExporter.data(for: note, as: .markdown)
        #expect(String(decoding: markdown, as: UTF8.self) == "**Bold** then plain\n\n- [x] done\n")
        let rich = try RTFCodec.decode(NoteExporter.data(for: note, as: .rtf))
        #expect(rich.string == "Bold then plain\n☑ done")
        #expect((rich.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        #expect((rich.attribute(.font, at: 8, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == false)
        // The pale ink of a dark sticky must not follow the text onto another app's white page.
        var pale = false
        rich.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
            if let color = (value as? NSColor)?.usingColorSpace(.sRGB), color.redComponent > 0.5 { pale = true }
        }
        #expect(!pale)
        #expect(ExportFormat.markdown.fileExtension == "md" && ExportFormat.rtf.fileExtension == "rtf")
    }

    @Test func exportAllWritesOneMarkdownFilePerStickyIntoANewFolder() throws {
        let store = try makeStore()
        try store.create(text: "Ideas\n☐ one")
        try store.create(text: "Ideas\nsecond sticky")
        try store.create(text: "Plans")
        let target = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        let first = try NoteExporter.exportAll(store.orderedNotes, into: target, now: date(2026, 11, 13), calendar: calendar)
        #expect(first.lastPathComponent == "Ztickies Export 2026-11-13")
        #expect(names(in: first) == ["Ideas 2.md", "Ideas.md", "Plans.md"])
        let texts = try names(in: first).map { try String(contentsOf: first.appendingPathComponent($0), encoding: .utf8) }
        #expect(texts.sorted() == ["Ideas\n\n- [ ] one\n", "Ideas\n\nsecond sticky\n", "Plans\n"])
        // A second export the same day never writes into, or over, the first.
        let second = try NoteExporter.exportAll(store.orderedNotes, into: target, now: date(2026, 11, 13), calendar: calendar)
        #expect(second.lastPathComponent == "Ztickies Export 2026-11-13 2")
        #expect(names(in: target) == ["Ztickies Export 2026-11-13", "Ztickies Export 2026-11-13 2"])
    }
}
