import Foundation
import Testing
@testable import ZtickiesCore

/// M10: search, tags, and the date views beside My order.
@MainActor
struct FindingTests {
    private func makeStore() throws -> (NoteStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (try NoteStore(layout: FileLayout(applicationSupport: root, development: true)), root)
    }

    private func setTextDate(_ store: NoteStore, _ id: UUID, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: store.layout.rtf(id).path)
    }

    // MARK: Search

    @Test func searchIgnoresCaseAccentsAndWidth() {
        var index = SearchIndex()
        let plain = UUID(), accented = UUID(), other = UUID(), wide = UUID()
        index.sync([(plain, "Meet at the cafe"), (accented, "Le Café du coin"), (other, "Tea only"), (wide, "ＣＡＦＥ")])
        #expect(index.matches("cafe") == [plain, accented, wide])
        #expect(index.matches("CAFÉ") == [plain, accented, wide])
        #expect(index.matches("tea") == [other])
        #expect(index.matches("coffee") == [])
    }

    @Test func anEmptySearchMeansNoFilter() {
        var index = SearchIndex()
        index.sync([(UUID(), "Anything")])
        #expect(index.matches("") == nil)
        #expect(index.matches("   ") == nil)
    }

    @Test func aHashtagCanBeTheEntireSearch() {
        var index = SearchIndex()
        let exact = UUID(), prefix = UUID(), noHash = UUID()
        index.sync([(exact, "Meet #Work"), (prefix, "Plan #workshop"), (noHash, "Do work")])
        #expect(index.matches("#work") == [exact, prefix])
        #expect(index.matches("meet #work") == [exact])
    }

    @Test func everyWordOfTheSearchMustBeInTheSticky() {
        var index = SearchIndex()
        let both = UUID(), one = UUID()
        index.sync([(both, "Buy eggs\nand some milk"), (one, "Buy milk")])
        #expect(index.matches("milk eggs") == [both])
        #expect(index.matches("milk") == [both, one])
        // Part of a word is enough.
        #expect(index.matches("mil") == [both, one])
    }

    @Test func arabicIsFoundWithOrWithoutItsMarks() {
        var index = SearchIndex()
        let marked = UUID(), bare = UUID()
        index.sync([(marked, "مُحَمَّد"), (bare, "محمد")])
        #expect(index.matches("محمد") == [marked, bare])
        #expect(index.matches("مُحمد") == [marked, bare])
        // An alef is found with or without its hamza, and a stretched word like the plain one.
        let hamza = UUID(), stretched = UUID()
        index.sync([(hamza, "أحمد"), (stretched, "سلـــام")])
        #expect(index.matches("احمد") == [hamza])
        #expect(index.matches("سلام") == [stretched])
    }

    @Test func theIndexFollowsTheNotes() {
        var index = SearchIndex()
        let a = UUID(), b = UUID()
        index.sync([(a, "milk"), (b, "milk")])
        #expect(index.matches("milk") == [a, b])
        // One sticky was edited and the other deleted.
        index.sync([(a, "bread")])
        #expect(index.matches("milk") == [])
        #expect(index.matches("bread") == [a])
    }

    // MARK: Tags

    @Test func aTagIsAHashAndAWord() {
        #expect(TagParser.tags(in: "Buy #milk and #Eggs") == ["milk", "Eggs"])
        #expect(TagParser.tags(in: "#work-life and #to_do, (#home)") == ["work-life", "to_do", "home"])
        #expect(TagParser.tags(in: "#café\n#日本") == ["café", "日本"])
        #expect(TagParser.tags(in: "#2026plan") == ["2026plan"])
        #expect(TagParser.tags(in: "No tags here") == [])
    }

    @Test func aHashInsideOtherTextIsNotATag() {
        // A number alone is an issue number or a count, not a tag.
        #expect(TagParser.tags(in: "issue #12") == [])
        #expect(TagParser.tags(in: "https://example.com/#top") == [])
        #expect(TagParser.tags(in: "a#b C#") == [])
        #expect(TagParser.tags(in: "# heading and ##double") == [])
        // A trailing hyphen is punctuation, not part of the tag.
        #expect(TagParser.tags(in: "#home- then") == ["home"])
    }

    @Test func theSameTagInAnotherSpellingIsOneTag() {
        #expect(TagParser.tags(in: "#Work then #work then #WORK") == ["Work"])
        #expect(TagParser.key("Café") == TagParser.key("cafe"))
        #expect(TagParser.has("cafe", in: "Meet at #Café today"))
        #expect(!TagParser.has("caf", in: "Meet at #Café today"))
    }

    @Test func theTagListCountsStickiesAndSortsByName() {
        let list = TagParser.list(in: ["#work #home", "#Work again #work", "nothing", "#aardvark"])
        #expect(list.map(\.name) == ["aardvark", "home", "work"])
        #expect(list.map(\.count) == [1, 1, 2])
        #expect(list.map(\.key) == ["aardvark", "home", "work"])
    }

    // MARK: Date views

    @Test func aDateViewKeepsPinnedFirstAndLeavesMyOrderAlone() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let day = 86_400.0, start = Date(timeIntervalSince1970: 1_700_000_000)
        let old = try store.create(text: "Old", at: start)
        let middle = try store.create(text: "Middle", at: start + day)
        let new = try store.create(text: "New", at: start + 2 * day)
        var details = old.details
        details.pinned = true
        try store.saveDetails(id: old.id, details: details)
        let mine = store.orderedNotes
        #expect(mine.map(\.id) == [old.id, new.id, middle.id])
        let dates = [old.id: start + 5 * day, middle.id: start + 9 * day, new.id: start + 7 * day]
        func view(_ arrangement: NoteArrangement) -> [UUID] {
            arrangement.arranged(mine) { dates[$0]! }.map(\.id)
        }
        #expect(view(.myOrder) == [old.id, new.id, middle.id])
        #expect(view(.createdNewest) == [old.id, new.id, middle.id])
        #expect(view(.createdOldest) == [old.id, middle.id, new.id])
        #expect(view(.editedNewest) == [old.id, middle.id, new.id])
        #expect(view(.editedOldest) == [old.id, new.id, middle.id])
        #expect(store.orderedNotes.map(\.id) == mine.map(\.id))
        #expect(NoteArrangement.myOrder.isDateView == false)
        #expect(NoteArrangement.allCases.filter(\.isDateView).count == 4)
    }

    @Test func stickiesWithTheSameDateKeepMyOrder() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let moment = Date(timeIntervalSince1970: 1_700_000_000)
        let a = try store.create(text: "A", at: moment)
        let b = try store.create(text: "B", at: moment)
        let mine = store.orderedNotes
        #expect(mine.map(\.id) == [b.id, a.id])
        #expect(NoteArrangement.createdNewest.arranged(mine) { _ in moment }.map(\.id) == [b.id, a.id])
        #expect(NoteArrangement.createdOldest.arranged(mine) { _ in moment }.map(\.id) == [b.id, a.id])
    }

    @Test func theTextDateChangesOnlyWhenTheTextChanges() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let note = try store.create(text: "First")
        let other = try store.create(text: "Other")
        let past = Date(timeIntervalSince1970: 1_600_000_000)
        try setTextDate(store, note.id, past)
        #expect(store.textEdited(note.id) == past)
        // Pin, colour, a move and a second save of the same text are not edits of the text.
        var details = note.details
        details.pinned = true
        details.color = .rose
        try store.saveDetails(id: note.id, details: details)
        try store.saveDetails(id: note.id, details: note.details)
        try store.move([note.id], to: .after(other.id))
        try store.save(store.notes[note.id]!)
        #expect(store.textEdited(note.id) == past)
        try store.save(store.notes[note.id]!.replacingRTF(RTFCodec.encode(NSAttributedString(string: "Second"))))
        #expect(store.textEdited(note.id) > past)
        #expect(try RTFCodec.decode(Data(contentsOf: store.layout.rtf(note.id))).string == "Second")
        // A sticky with no file to ask falls back to its record's time.
        #expect(store.textEdited(UUID()) == .distantPast)
    }

    // MARK: Arrange by date

    @Test func arrangeRewritesMyOrderWithTheRanksItAlreadyHas() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try store.create(text: "A"), b = try store.create(text: "B")
        let c = try store.create(text: "C"), d = try store.create(text: "D")
        var details = c.details
        details.pinned = true
        try store.saveDetails(id: c.id, details: details)
        #expect(store.orderedNotes.map(\.id) == [c.id, d.id, b.id, a.id])
        let ranks = Set(store.notes.values.map(\.details.rank))
        let stamp = { (id: UUID) in try FileManager.default.attributesOfItem(atPath: store.layout.details(id).path)[.modificationDate] as! Date }
        let before = try stamp(b.id)
        try store.arrange([c.id, a.id, b.id, d.id], at: Date() + 60)
        #expect(store.orderedNotes.map(\.id) == [c.id, a.id, b.id, d.id])
        // No new ranks: the same keys, dealt out again. A sticky that keeps its rank is not rewritten.
        #expect(Set(store.notes.values.map(\.details.rank)) == ranks)
        #expect(try stamp(b.id) == before)
        #expect(store.notes[b.id]?.details.edited == b.details.edited)
        let fresh = try NoteStore(layout: store.layout)
        try fresh.load()
        #expect(fresh.orderedNotes.map(\.id) == [c.id, a.id, b.id, d.id])
    }

    @Test func arrangeRefusesAnOrderThatIsNotTheWholeSetOfStickies() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try store.create(text: "A"), b = try store.create(text: "B")
        let was = store.orderedNotes.map(\.id)
        #expect(throws: NoteStoreError.self) { try store.arrange([a.id]) }
        #expect(throws: NoteStoreError.self) { try store.arrange([a.id, a.id]) }
        #expect(throws: NoteStoreError.self) { try store.arrange([a.id, b.id, UUID()]) }
        #expect(store.orderedNotes.map(\.id) == was)
    }

    @Test func arrangeThroughTheDraftsKeepsAPendingEdit() throws {
        let (store, root) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let autosaver = Autosaver(store: store)
        let drafts = NoteDrafts(store: store, autosaver: autosaver)
        let a = try store.create(text: "A"), b = try store.create(text: "B")
        try drafts.update(id: a.id, rtfData: RTFCodec.encode(NSAttributedString(string: "A, edited")))
        try drafts.arrange([a.id, b.id])
        #expect(drafts.orderedNotes.map(\.id) == [a.id, b.id])
        #expect(store.notes[a.id]?.plainText == "A, edited")
    }
}

@Suite struct CardTextRuleTests {
    @Test func everyWrittenTagHasItsPlace() {
        let text = "Buy #milk and #Milk, not a#b or #1, then #long-tag-."
        #expect(TagParser.ranges(in: text).map { String(text[$0]) } == ["#milk", "#Milk", "#long-tag"])
        // The list of tags still names each tag once, as first written.
        #expect(TagParser.tags(in: text) == ["milk", "long-tag"])
    }

    @Test func aLineReadsTheWayItsFirstLetterDoes() {
        #expect(TextDirection.isRightToLeft("مرحبا بالعالم"))
        #expect(TextDirection.isRightToLeft("123 - שלום"))
        #expect(!TextDirection.isRightToLeft("Hello مرحبا"))
        #expect(!TextDirection.isRightToLeft("42"))
        #expect(!TextDirection.isRightToLeft(""))
    }
}
