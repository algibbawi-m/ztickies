#if DEBUG
import AppKit
import SwiftUI
import ZtickiesCore

/// The Sticky colours setting (owner, Nov 17), on made-up notes with settings kept in memory: what each
/// card, the minis' source and the Focus paper show in each mode; that the per-sticky colour pickers go away;
/// and that no note's file changes by a single byte. Run with `-ZtickiesColoursCheck YES`.
/// Not covered: the right-click menu (only its switch is read), the cross-dissolve's look, a real hover.
@MainActor
enum ColoursCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesColoursCheck") }

    private static let saved: [NoteColor] = [.butter, .rose, .sky, .mint, .stone]

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Colours-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        for (index, color) in saved.enumerated().reversed() {
            _ = try store.create(text: "Colour sample \(index + 1)\nMade-up text.", color: color)
        }
        report("isolated fixture ready: \(saved.count) made-up stickies; the owner's notes and settings untouched")
        return store
    }

    /// `-ZtickiesStickyColours one|random [-ZtickiesOneColour lilac]`, for stills of each mode. Only while settings
    /// live in memory (a film or a check), so the owner's own choice is never changed.
    static func applyLaunchChoice() {
        guard Preferences.isolated,
              let raw = UserDefaults.standard.string(forKey: "ZtickiesStickyColours"),
              let mode = StickyColours.Mode(rawValue: raw) else { return }
        if let one = UserDefaults.standard.string(forKey: "ZtickiesOneColour").flatMap(NoteColor.init(rawValue:)) {
            Preferences.oneColour = one
        }
        Preferences.stickyColours = mode
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let before = (Preferences.stickyColours, Preferences.oneColour)
            do {
                try await run(coordinator, store: store)
                report("PASS Sticky colours: one colour, random and back, display only; the right-click menu, "
                       + "the cross-dissolve and a real hover remain manual")
            } catch { fail(error.localizedDescription) }
            Preferences.stickyColours = before.0
            Preferences.oneColour = before.1
            NSApp.terminate(nil)
        }
    }

    private static func run(_ coordinator: OverlayCoordinator, store: NoteStore) async throws {
        func model() throws -> SpreadModel {
            guard let model = coordinator.checkSpreadModel else { throw CheckError.failed("no spread model") }
            return model
        }
        func disk() throws -> NoteStore {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh
        }
        /// Every file in the notes folder, byte for byte.
        func files() throws -> [String: Data] {
            let folder = store.layout.notes
            var all: [String: Data] = [:]
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                all[name] = try Data(contentsOf: folder.appendingPathComponent(name))
            }
            return all
        }
        func name(_ index: Int) -> String { Theme.paperNames[index] }
        func index(_ color: NoteColor) -> Int { NoteColor.allCases.firstIndex(of: color)! }
        let savedByID = Dictionary(uniqueKeysWithValues: store.orderedNotes.map { ($0.id.uuidString, $0.details.color) })

        try check(Preferences.stickyColours == .own, "the setting starts at each note's own colour: \(Preferences.stickyColours)")
        try check(Preferences.oneColour == .butter, "the one colour starts at Butter: \(Preferences.oneColour)")
        let start = try files()
        try check(start.count == saved.count * 2, "two files per sticky: \(start.count)")

        coordinator.toggleSpread()
        guard await wait({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false }) else {
            throw CheckError.failed("the spread did not open")
        }

        /// Each card shows `expected(id)`, and its VoiceOver name says so.
        func shows(_ expected: (String) -> NoteColor, _ step: String) throws {
            let cards = try model().cards
            try check(cards.count == saved.count, "\(step): \(cards.count) cards")
            for card in cards {
                let want = index(expected(card.id))
                try check(card.colorIndex == want, "\(step): \(card.title) shows \(name(card.colorIndex)), not \(name(want))")
                try check(card.accessibilityName.hasPrefix("\(name(want)) sticky"), "\(step): VoiceOver says \(card.accessibilityName)")
            }
        }

        // 1. Each sticky's own colour: today's behaviour, and every picker is there.
        try shows({ savedByID[$0]! }, "own")
        try check(try model().colourPicking, "own: the colour can be chosen")
        try await pickers(model(), present: true, "own")
        report("PASS by default each sticky shows its own colour and the colour pickers are there")

        // 2. One colour: Lilac on every card, in Focus too; no picker anywhere.
        Preferences.oneColour = .lilac
        Preferences.stickyColours = .one
        await settle()
        try shows({ _ in .lilac }, "one colour")
        try check(!(try model().colourPicking), "one colour: the right-click menu's Colour is switched off")
        try await pickers(model(), present: false, "one colour")
        coordinator.checkFocus(1)
        guard await wait({ coordinator.phase == .focus && coordinator.checkSpreadModel?.focus?.isAnimating == false }) else {
            throw CheckError.failed("Focus did not open")
        }
        let document = try model().focus?.document
        try check(document?.colorIndex == index(.lilac), "one colour: the open sticky's paper is \(document.map { name($0.colorIndex) } ?? "missing")")
        try check(!Preferences.colourPicking, "one colour: the format bar's colour dot is switched off")
        let narrow = try document.map { try formatBar($0, "one colour") }
        coordinator.checkEscape()
        guard await wait({ coordinator.checkSpreadModel?.focus == nil && coordinator.phase == .spread }) else {
            throw CheckError.failed("Focus did not close")
        }
        try check(try files() == start, "one colour: a note's file changed")
        report("PASS One colour shows every card and the open sticky in Lilac; the footer, menu and format bar pickers are gone")

        // 3. Random: the rule's colour for each id, the same after the notes are read again from disk.
        Preferences.stickyColours = .random
        await settle()
        let rule: (String) -> NoteColor = {
            StickyColours.shown(saved: .butter, id: $0, mode: .random, one: .butter)
        }
        try shows(rule, "random")
        let reloaded = try disk().orderedNotes.map { SpreadCard(note: $0) }
        let open = try model().cards
        for card in reloaded {
            try check(open.first(where: { $0.id == card.id })?.colorIndex == card.colorIndex,
                      "random: \(card.title) shows another colour after a reload")
        }
        let spread = Set(open.map(\.colorIndex))
        try check(!(try model().colourPicking), "random: the right-click menu's Colour is switched off")
        try await pickers(model(), present: false, "random")
        try check(try files() == start, "random: a note's file changed")
        report("PASS Random shows the rule's colour for each sticky (\(open.map { name($0.colorIndex) }.joined(separator: ", "))), "
               + "\(spread.count) different, the same after a reload")

        // 4. Back to each note's own colour: every saved colour returns; the files never changed.
        Preferences.stickyColours = .own
        await settle()
        try shows({ savedByID[$0]! }, "own again")
        try check(try model().colourPicking, "own again: the colour can be chosen")
        try await pickers(model(), present: true, "own again")
        // The same editor document, kept by the spread, is back to its saved paper, and its format bar has the dot.
        if let document {
            let own = index(savedByID[document.id.uuidString]!)
            try check(document.colorIndex == own, "own again: the kept editor shows \(name(document.colorIndex)), not \(name(own))")
            let wide = try formatBar(document, "own again")
            let room = Theme.formatBarTarget + Theme.formatBarGap
            try check(narrow.map { abs(wide - $0 - room) < 1 } == true,
                      "the format bar is \(narrow ?? 0) pt without the dot and \(wide) pt with it, not \(room) pt more")
        }
        try check(try files() == start, "the notes' files are not byte for byte the same")
        report("PASS back to each note's own colour: every saved colour returns; all \(start.count) files unchanged byte for byte")

        coordinator.toggleSpread()
        _ = await wait({ coordinator.phase == .idle })
    }

    /// The hover footer of the fixture's first sticky, drawn on its own, as it is now and with the switch the
    /// other way. The two pictures must differ: only the palette glyph depends on the switch.
    /// (The accessibility tree of a view drawn off screen could not be read inside the app: it came back empty.)
    private static func pickers(_ model: SpreadModel, present: Bool, _ step: String) async throws {
        guard let card = model.cards.first(where: { $0.title == "Colour sample 1" }) else {
            throw CheckError.failed("\(step): no card")
        }
        let side = model.layout.side
        func picture() -> Data? {
            let view = CardHover(model: model, card: card, hovered: true, edited: { _ in Date(timeIntervalSince1970: 0) },
                                 act: { _ in })
                .frame(width: side, height: side)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return renderer.nsImage?.tiffRepresentation
        }
        try check(model.colourPicking == present, "\(step): the colour pickers' switch is \(model.colourPicking)")
        let now = picture()
        model.colourPicking.toggle()
        let other = picture()
        model.colourPicking.toggle()
        try check(now != nil && other != nil, "\(step): the footer could not be drawn")
        try check(now != other, "\(step): the footer looks the same with and without the colour picker")
    }

    /// The format bar's width: one button narrower without the colour dot.
    private static func formatBar(_ document: EditorDocument, _ step: String) throws -> CGFloat {
        let renderer = ImageRenderer(content: FormatBar(document: document, act: { _ in }).fixedSize())
        guard let size = renderer.nsImage?.size, size.width > 0 else {
            throw CheckError.failed("\(step): the format bar could not be drawn")
        }
        return size.width
    }


    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func settle(_ milliseconds: Int = 500) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    private static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<240 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw CheckError.failed(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesColoursCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
