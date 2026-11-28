#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated M7b check: drag to rearrange, through the real spread window. It sends the window the
/// same mouse-down, mouse-dragged and mouse-up events a hand would cause (inside this app only: no
/// permission, and the real pointer does not move). Launch with `-ZtickiesDragCheck 6`, or a count of 60
/// or more to also check scrolling at the edge; add `-ZtickiesDragCheckReduced YES` for the Reduce Motion
/// path. It never opens the owner's notes.
/// Not covered here: how the carried card feels in the hand.
@MainActor
enum DragCheck {
    nonisolated private static var count: Int { UserDefaults.standard.integer(forKey: "ZtickiesDragCheck") }
    nonisolated private static var tearOffRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesTearOffFixture") }
    nonisolated private static var freePlacementRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesFreePlacementFixture") }
    nonisolated private static var newStickyRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesNewStickyFixture") }
    nonisolated static var isRequested: Bool {
        count >= 6 || (count == 2 && (tearOffRequested || freePlacementRequested || newStickyRequested))
    }
    nonisolated static var usesLegacyGrid: Bool { isRequested && !freePlacementRequested && !newStickyRequested }

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        // `-ZtickiesDragCheckReduced YES` runs the same steps on the Reduce Motion path, for this process only.
        if UserDefaults.standard.bool(forKey: "ZtickiesDragCheckReduced") { MotionTuning.shared.reduceMotionOverride = true }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M7b-\(UUID().uuidString)")
        let store = try NoteStore(layout: FileLayout(applicationSupport: root, development: true))
        var made: [Note] = []
        for index in (1...count).reversed() {
            let color: NoteColor = newStickyRequested && index == 1 ? .lilac : .sky
            made.append(try store.create(text: "Drag sample \(index)\nSynthetic text.", color: color))
        }
        // Samples 1 and 2 are pinned, so the wall between pinned stickies and the rest can be checked.
        let pinnedCount = tearOffRequested || freePlacementRequested || newStickyRequested ? 0 : 2
        for note in made.suffix(pinnedCount) {
            var details = store.notes[note.id]!.details
            details.pinned = true
            try store.saveDetails(id: note.id, details: details)
        }
        report("isolated fixture ready: \(count) stickies, \(pinnedCount) pinned; existing notes untouched")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?, out: OutStickyController) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else {
                fail("spread did not open")
                NSApp.terminate(nil)
                return
            }
            do {
                let run = Run(coordinator: coordinator, store: store)
                if newStickyRequested {
                    try await run.newSticky()
                    try await run.floatingNewSticky(out)
                } else if freePlacementRequested {
                    try await run.freePlacement(out)
                } else if tearOffRequested {
                    try await run.tearOff(out)
                } else {
                    try await run.all()
                }
                try check(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "the app in front stayed in front")
                if !tearOffRequested && !freePlacementRequested && !newStickyRequested {
                    report("PASS M7b drag to rearrange; how the carried card feels in the hand remains manual")
                }
            } catch { fail(error.localizedDescription) }
            NSApp.terminate(nil)
        }
    }

    private static func mouse(_ type: NSEvent.EventType, at point: CGPoint, in panel: NSWindow,
                              flags: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: panel.frame.height - point.y),
                                             modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        panel.sendEvent(event)
    }

    static func clickPinToScreen(_ index: Int, on model: SpreadModel, in panel: NSWindow) async {
        let card = model.cards[index]
        model.hoveredID = card.id
        try? await Task.sleep(for: .milliseconds(250))
        let slot = model.layout.slots[model.place(of: index)]
        let centre = card.lean.center(in: slot)
        let side = model.layout.side
        let scale = model.reduced ? 1 : Theme.hoverScale
        let anchor = CGPoint(x: centre.x, y: centre.y - model.scrollOffset - (model.reduced ? 0 : Theme.hoverRise))
        let glyph = CGPoint(x: anchor.x + (Theme.outPadding + Theme.stickyButtonTextInset
                                          + Theme.outFootGlyphSize / 2 - side / 2) * scale,
                            y: anchor.y + (side - Theme.footerHeight) / 2 * scale)
        let point = KeptPaperGeometry.turned(glyph, about: anchor, degrees: card.tilt)
        await click(point, in: panel)
    }

    static func clickPutAway(_ paper: KeptPaper, in panel: NSWindow) async {
        let frame = paper.frameWithFoot
        let glyph = CGPoint(x: frame.minX + Theme.outPadding + Theme.outFootGlyphSize / 2,
                            y: frame.maxY - Theme.outFootHeight / 2)
        let point = KeptPaperGeometry.turned(glyph, about: CGPoint(x: frame.midX, y: frame.minY), degrees: paper.tilt)
        await click(point, in: panel)
    }

    private static func click(_ point: CGPoint, in panel: NSWindow) async {
        mouse(.leftMouseDown, at: point, in: panel)
        try? await Task.sleep(for: .milliseconds(15))
        mouse(.leftMouseUp, at: point, in: panel)
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore

        var model: SpreadModel { coordinator.checkSpreadModel! }
        var panel: NSWindow { coordinator.checkSpreadPanel! }
        func ids() -> [String] { model.cards.map(\.id) }
        func titles() -> [String] { model.cards.map(\.title) }
        func numbers() -> [Int] { titles().map { Int($0.split(separator: " ").last ?? "") ?? -1 } }

        func disk() throws -> NoteStore {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh
        }

        /// Every details file, by sticky.
        func records() throws -> [String: Data] {
            var all: [String: Data] = [:]
            for id in store.notes.keys { all[id.uuidString] = try Data(contentsOf: store.layout.details(id)) }
            return all
        }

        /// A slot's centre on screen, in the spread window's top-left coordinates.
        func slot(_ index: Int) -> CGPoint {
            let slot = model.layout.slots[index]
            return CGPoint(x: slot.midX, y: slot.midY - model.scrollOffset)
        }

        func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            DragCheck.mouse(type, at: point, in: panel, flags: flags)
        }

        func pause(_ milliseconds: Int = 12) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

        func press(_ point: CGPoint) async {
            mouse(.leftMouseDown, point)
            await pause()
        }

        func carry(from: CGPoint, to: CGPoint, steps: Int = 14, _ flags: NSEvent.ModifierFlags = []) async {
            for step in 1...steps {
                let share = CGFloat(step) / CGFloat(steps)
                mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share), flags)
                await pause()
            }
        }

        func release(_ point: CGPoint) async {
            mouse(.leftMouseUp, point)
            await pause(60)
        }

        /// Lets the cards reach their places and the screen be drawn, as they are before a hand's next press.
        /// A press in the same instant as an undo would land on the picture of the order before it.
        func settle() async { await pause(600) }

        /// The pointer stops: after the swing's rest the board answers (SPATIAL.md 4.5).
        func rest() async { await pause(200) }

        func newSticky() async throws {
            let original = ids()
            func frame(_ id: String) -> CGRect? {
                guard let index = ids().firstIndex(of: id) else { return nil }
                let slot = model.layout.slots[index]
                let center = model.cards[index].lean.center(in: slot)
                return CGRect(x: center.x - slot.width / 2, y: center.y - slot.height / 2 - model.scrollOffset,
                              width: slot.width, height: slot.height)
            }
            let existing = original.compactMap(frame)
            try check(existing.count == 2, "the board has the two original stickies")
            for save in [true, false] {
                coordinator.newSticky()
                guard await wait({ model.focus?.isAnimating == false }), let focus = model.focus,
                      let newFrame = frame(focus.card.id), !original.contains(focus.card.id) else {
                    throw CheckError.failed("a new sticky did not open in Focus")
                }
                try check(original.compactMap(frame) == existing, "making a new sticky moved an existing sticky")
                try check(!existing.contains(where: { $0.intersects(newFrame) }), "the new sticky covers an existing sticky")
                if save {
                    guard let editor = coordinator.checkEditor else { throw CheckError.failed("no new sticky editor") }
                    editor.insertText("A third sticky", replacementRange: editor.selectedRange())
                }
                coordinator.checkEscape()
                guard await wait({ model.focus == nil && coordinator.phase == .spread }) else {
                    throw CheckError.failed("the new sticky did not leave Focus")
                }
                await settle()
                try check(original.compactMap(frame) == existing, "leaving Focus moved an existing sticky")
                try check(((try disk()).notes[focus.document.id] != nil) == save,
                          "the new sticky did not save or discard as expected")
            }
            guard let index = ids().firstIndex(of: original[0]) else {
                throw CheckError.failed("the first original sticky is missing")
            }
            coordinator.checkFocus(index)
            guard await wait({ model.focus?.card.id == original[0] && model.focus?.isAnimating == false }) else {
                throw CheckError.failed("the original sticky did not open in Focus")
            }
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            clipboard.setString("A pasted sticky", forType: .string)
            coordinator.pasteSticky(from: clipboard)
            guard await wait({ model.focus?.card.title == "A pasted sticky" && model.focus?.isAnimating == false }) else {
                throw CheckError.failed("the pasted sticky did not open in Focus")
            }
            try check(original.compactMap(frame) == existing, "pasting a new sticky from Focus moved an existing sticky")
            report("PASS existing stickies keep the same screen frames while creating, saving, discarding and pasting a sticky")
        }

        func floatingNewSticky(_ out: OutStickyController) async throws {
            coordinator.close()
            try check(coordinator.phase == .idle, "the board starts closed")
            let original = Set(store.notes.keys)
            for write in [false, true] {
                let pointer = NSEvent.mouseLocation
                guard let screen = ScreenResolver.pointerScreen(at: pointer) else {
                    throw CheckError.failed("no screen at the pointer")
                }
                coordinator.newSticky()
                try check(!coordinator.isBoardOpen, "New Sticky reopened the board")
                guard let sticky = out.checkStickies.last, let id = sticky.note,
                      let model = out.checkModel(sticky.id), let panel = out.checkPanel(sticky.id),
                      let editor = out.checkEditor else { throw CheckError.failed("no floating sticky editor") }
                let placement = OutStickyGeometry.birth(tip: pointer, screen: screen.frame, visible: screen.visibleFrame,
                                                        topInset: ScreenResolver.topInset(of: screen),
                                                        metrics: Theme.outStickyMetrics)
                try check(model.placement == placement, "the floating sticky uses the dictation position at the pointer")
                guard await wait({ panel.isKeyWindow && panel.firstResponder === editor }) else {
                    throw CheckError.failed("the floating sticky did not take the keyboard")
                }
                try check(editor.string.isEmpty && editor.selectedRange() == NSRange(location: 0, length: 0),
                          "the blank floating sticky has its caret at the start")
                if write {
                    sendKey("x", code: 7, to: panel)
                    try check(editor.string == "x", "typed text goes straight to the floating sticky")
                }
                sendKey("\u{1B}", code: 53, to: panel)
                try check(out.checkEditor == nil && !panel.isKeyWindow, "Escape returned the keyboard")
                let saved = try disk()
                if write {
                    try check(saved.notes[id]?.plainText == "x", "typed text survived reopening the store")
                    try check(out.checkStickies.contains { $0.note == id }, "Escape leaves a written sticky on screen")
                    out.putAwayAll()
                    coordinator.toggleSpread()
                    guard await wait({ coordinator.phase == .spread && self.ids().contains(id.uuidString) }) else {
                        throw CheckError.failed("the typed sticky did not appear on the board")
                    }
                } else {
                    try check(Set(saved.notes.keys) == original && out.checkStickies.isEmpty,
                              "leaving a blank sticky leaves no note or window")
                }
            }
            report("PASS the closed-board shortcut opens a floating editor at the pointer, discards a blank sticky and saves typed text to the board")
        }

        /// The middle of the gap after card `index`, on screen: half-way to the next card in its row, or as far past
        /// its edge at the end of a row.
        func gap(after index: Int) -> CGPoint {
            let slots = model.layout.slots, slot = slots[index]
            let half = (slots[1].minX - slots[0].maxX) / 2
            let x = slots.indices.contains(index + 1) && abs(slots[index + 1].midY - slot.midY) < 1
                ? (slot.maxX + slots[index + 1].minX) / 2 : slot.maxX + half
            return CGPoint(x: x, y: slot.midY - model.scrollOffset)
        }

        func tearOff(_ out: OutStickyController) async throws {
            let order = ids()
            guard order.count == 2, let id = UUID(uuidString: order[0]), let screen = panel.screen else {
                throw CheckError.failed("missing tear-off fixture")
            }
            let bounds = model.layout.slots.reduce(CGRect.null) { $0.union($1) }
            let margin = Theme.tearOffMargin(cardWidth: model.layout.side)
            let direction: CGFloat = NSApp.userInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            let edge = direction < 0 ? bounds.minX : bounds.maxX
            let near = CGPoint(x: edge + direction * (margin - 4), y: bounds.midY)
            let far = CGPoint(x: edge + direction * (margin + 12), y: bounds.midY)
            try check(far.x > 0 && far.x < model.screenSize.width, "the display has room past two cards")

            await press(slot(0))
            await carry(from: slot(0), to: near)
            await rest()
            try check(!model.tearOffReady, "the hint is hidden just inside the margin")
            await release(near)
            await settle()
            try check(ids() == Array(order.reversed()) && out.checkStickies.isEmpty,
                      "a drop just inside the margin rearranges")
            try check(coordinator.checkUndo(), "rearranging can be undone")
            await settle()
            let before = try records()
            report("PASS a drop just inside the tear-off margin rearranges")

            func drop(at point: CGPoint) async throws -> (OutStickies.ID, CGRect) {
                guard let index = ids().firstIndex(of: order[0]) else {
                    throw CheckError.failed("the board lost the sticky")
                }
                let start = model.cards[index].lean.center(in: model.layout.slots[index])
                await press(start)
                await carry(from: start, to: point)
                try check(model.tearOffReady, "a valid tear-off shows its hint")
                let global = panel.convertPoint(toScreen: CGPoint(x: point.x, y: panel.frame.height - point.y))
                await release(point)
                await settle()
                try check(model.notesOut.contains(order[0]) && ids() == order, "the card is marked in its original place")
                guard let sticky = out.checkStickies.first(where: { $0.note == id && $0.phase == .staying }),
                      let saved = Preferences.keptStickyPlacements.first(where: { $0.note == id }) else {
                    throw CheckError.failed("the dropped sticky is not staying")
                }
                let expected = OutStickyGeometry.centredKeptFrame(at: global, height: saved.frame.height,
                                                                   visible: screen.visibleFrame, metrics: Theme.outStickyMetrics)
                try check(abs(saved.frame.midX - expected.midX) < 1 && abs(saved.frame.midY - expected.midY) < 1,
                          "the saved frame \(saved.frame) is centred on the release point, expected \(expected)")
                coordinator.toggleSpread()
                guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the board did not close") }
                try check(out.checkPanel(sticky.id)?.isVisible == true && out.checkPanel(sticky.id)?.isOnActiveSpace == true,
                          "the sticky remains on the desktop after the board closes")
                return (sticky.id, saved.frame)
            }

            let first = try await drop(at: far)
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("the board did not reopen") }
            let next = try await drop(at: CGPoint(x: far.x, y: far.y + model.layout.side / 2))
            try check(first.0 == next.0 && first.1 != next.1 && out.checkStickies.count == 1,
                      "repeating the drag moves the existing sticky")
            try check(try disk().orderedNotes.map(\.id.uuidString) == order && records() == before,
                      "tearing off never rewrites a note")
            report("PASS tear-off keeps the original note on this desktop, and a second tear-off moves its one window")
        }

        func freePlacement(_ out: OutStickyController) async throws {
            let order = ids()
            let before = try records()
            guard order.count == 2, let first = UUID(uuidString: order[0]), let second = UUID(uuidString: order[1]),
                  let board = model.freePlacementBoard else { throw CheckError.failed("missing free-placement fixture") }

            func center(_ index: Int) -> CGPoint {
                let center = model.cards[index].lean.center(in: model.layout.slots[index])
                return CGPoint(x: center.x, y: center.y - model.scrollOffset)
            }
            func close(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1 }
            let start = center(0)
            let point = CGPoint(x: model.screenSize.width * 0.18 + 3, y: model.screenSize.height * 0.68 + 7)
            let grab = CGSize(width: 13, height: -9)
            let pressPoint = CGPoint(x: start.x + grab.width, y: start.y + grab.height)
            let releasePoint = CGPoint(x: point.x + grab.width, y: point.y + grab.height)
            await press(pressPoint)
            await carry(from: pressPoint, to: releasePoint)
            try check(!model.tearOffReady && Preferences.boardPositions[board]?[first] == nil,
                      "a plain drag neither tears off nor saves before release")
            await release(releasePoint)
            await settle()
            try check(close(center(0), point) && ids() == order && out.checkStickies.isEmpty,
                      "the first sticky stays at the exact content-space drop point")
            try check(coordinator.checkUndo(), "Command-Z did not undo placement")
            await settle()
            try check(close(center(0), start) && Preferences.boardPositions[board]?[first] == nil,
                      "Undo restored the original grid point")

            await press(start)
            await carry(from: start, to: point)
            await release(point)
            await settle()
            let next = center(1)
            await press(next)
            await carry(from: next, to: point)
            await release(point)
            await settle()
            try check(close(center(0), point) && close(center(1), point) && model.inDrawingOrder([0, 1]).last == 1,
                      "dropping onto another sticky layers the moved sticky in front")
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the board did not close") }
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("the board did not reopen") }
            try check(close(center(0), point) && close(center(1), point) && ids() == order,
                      "both exact positions survived reopening the board")
            await press(point)
            await release(point)
            guard await wait({ coordinator.phase == .focus && model.focus?.card.id == second.uuidString }) else {
                throw CheckError.failed("clicking an overlap did not open the front sticky")
            }
            coordinator.checkEscape()
            guard await wait({ coordinator.phase == .spread && model.focus == nil }) else {
                throw CheckError.failed("the front sticky did not close")
            }
            report("PASS release saves the exact point, Undo restores it, and overlaps keep the front sticky after reopening")

            // The covered sticky comes in front while it is pointed at, so a click on it opens it. The saved
            // layers stay as they were.
            model.hoveredID = order[0]
            await pause(150)
            await press(point)
            await release(point)
            guard await wait({ coordinator.phase == .focus && model.focus?.card.id == order[0] }) else {
                throw CheckError.failed("clicking the pointed, covered sticky did not open it")
            }
            coordinator.checkEscape()
            guard await wait({ coordinator.phase == .spread && model.focus == nil }) else {
                throw CheckError.failed("the covered sticky did not close")
            }
            model.hoveredID = nil
            await pause(150)
            try check(model.inDrawingOrder([0, 1]).last == 1 && close(center(0), point) && close(center(1), point),
                      "pointing at a covered sticky changed a saved layer or position")
            report("PASS the covered sticky comes in front while pointed at, and the saved layers stay")

            let tearPoint = CGPoint(x: point.x + 40, y: point.y - 40)
            await press(point)
            await carry(from: point, to: tearPoint)
            key("", flags: .option, code: 58, type: .flagsChanged)
            try check(model.tearOffReady, "Option-drag did not show Keep on Screen")
            await release(tearPoint)
            key("", flags: [], code: 58, type: .flagsChanged)
            await settle()
            try check(out.checkStickies.contains { $0.note == second && $0.phase == .staying },
                      "Option-drag did not tear off the front sticky")
            try check(close(center(1), point) && (try records()) == before,
                      "placement and tear-off changed a note file or lost the board position")
            report("PASS Option-drag tears off without changing the saved board point or note files")

            // Put Away sends the sticky on screen back up. Its card is where it was on the board (owner, Nov 25).
            out.putAwayAll()
            guard await wait({ out.checkStickies.isEmpty && !model.notesOut.contains(order[1]) }) else {
                throw CheckError.failed("Put Away did not put the torn-off sticky away")
            }
            await settle()
            try check(close(center(0), point) && close(center(1), point) && ids() == order
                      && Preferences.boardPositions[board]?[second] != nil && (try records()) == before,
                      "Put Away moved the sticky from its saved spot on the board")
            report("PASS Put Away returns the sticky to the same spot on the board")

            await DragCheck.clickPinToScreen(1, on: model, in: panel)
            guard await wait({ model.notesOut == [order[1]] }),
                  let sticky = out.checkStickies.first, let floating = out.checkModel(sticky.id),
                  let floatingPanel = out.checkPanel(sticky.id) else {
                throw CheckError.failed("clicking Keep on screen did not make a floating sticky")
            }
            let expectedX = panel.frame.minX + point.x
            let expectedTop = panel.frame.maxY - point.y + model.layout.side / 2
            try check(coordinator.phase == .spread && sticky.note == second && sticky.phase == .staying
                      && abs(floating.placement.centreX - expectedX) < 1 && abs(floating.placement.edgeY - expectedTop) < 1,
                      "the click did not leave the board open with the original sticky at its board position")
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the board did not close after pinning") }
            try check(floatingPanel.isVisible && floatingPanel.isOnActiveSpace
                      && out.checkStickies.first?.phase == .staying && (try records()) == before,
                      "closing the board lost the pinned sticky or changed the saved notes")
            report("PASS Keep on screen keeps the board open, pins the original sticky at its board position, and stays after closing")
        }

        func all() async throws {
            let pinnedBefore = model.cards.map(\.pinned)
            try check(Array(numbers().prefix(6)) == [1, 2, 3, 4, 5, 6] && Array(pinnedBefore.prefix(3)) == [true, true, false],
                      "fixture order: \(numbers().prefix(6))")

            // 1. A plain click still opens the sticky. So does a press that moves less than 4 pt.
            for nudge in [CGFloat(0), 2] {
                let target = ids()[3]
                await press(slot(3))
                if nudge > 0 { mouse(.leftMouseDragged, CGPoint(x: slot(3).x + nudge, y: slot(3).y)); await pause() }
                await release(CGPoint(x: slot(3).x + nudge, y: slot(3).y))
                guard await wait({ coordinator.phase == .focus && model.focus?.card.id == target && model.focus?.isAnimating == false }) else {
                    throw CheckError.failed("a click that moved \(Int(nudge)) pt did not open the sticky")
                }
                try check(model.drag == nil, "a click is not a drag")
                coordinator.checkEscape()
                guard await wait({ model.focus == nil && coordinator.phase == .spread }) else { throw CheckError.failed("leaving Focus") }
                // The cards take clicks again only once the screen has been drawn without the editor.
                await pause(150)
            }
            report("PASS a plain click, and a press that moves 2 pt, still open the sticky")

            // 2. A quick carry moves nothing; resting over the gap after sample 6, the others make room. Moved
            // onto the open place, it stays open; the drop slides the card in there.
            let before = try records()
            let order = ids()
            let lean = model.cards[2].lean
            let side = model.layout.side
            await press(slot(2))
            await carry(from: slot(2), to: gap(after: 5))
            guard let drag = model.drag else { throw CheckError.failed("a press and a carry did not pick the card up") }
            try check(drag.cardID == order[2], "the carried card is sample 3")
            try check(drag.intent == .stay && model.place(of: 3) == 3,
                      "a quick carry moves nothing: \(drag.intent), the next card at place \(model.place(of: 3))")
            await rest()
            try check(model.drag?.gap == 5 && model.place(of: 3) == 2 && model.place(of: 4) == 3 && model.place(of: 5) == 4,
                      "at rest over a gap, the others make room: \(String(describing: model.drag?.intent))")
            try check(model.tradeMark == nil, "no landing mark over a gap")
            let drop = CGPoint(x: slot(5).x - 3, y: slot(5).y + 4)
            await carry(from: gap(after: 5), to: drop, steps: 6)
            await rest()
            try check(model.drag?.gap == 5, "over the open place the place stays open: \(String(describing: model.drag?.intent))")
            try check(try records() == before, "nothing is written while the card is in the hand")
            await release(drop)
            await settle()
            try check(model.drag == nil, "the drop ends the drag")
            try check(Array(numbers().prefix(6)) == [1, 2, 4, 5, 6, 3], "the dropped card is three places along: \(numbers().prefix(6))")
            let after = try records()
            try check(after.filter { before[$0.key] != $0.value }.map(\.key) == [order[2]], "the move rewrote one file only")
            let saved = try disk()
            try check(saved.orderedNotes.map(\.id.uuidString) == ids(), "the new order is on disk")
            let dropped = saved.notes[UUID(uuidString: order[2])!]!.details.lean
            try check(abs(dropped.offsetX + 3 / Double(side)) < 0.002 && abs(dropped.offsetY - 4 / Double(side)) < 0.002,
                      "dropped a little low and left, it sits a little low and left: \(dropped.offsetX), \(dropped.offsetY)")
            try check(abs(dropped.tiltDegrees) >= PaperTilt.minimumDegrees && abs(dropped.tiltDegrees) <= PaperTilt.maximumDegrees,
                      "the new tilt is within the paper limits: \(dropped.tiltDegrees)")
            try check(model.cards[5].lean == dropped, "the card shows its new lean")
            report("PASS a drop in a gap slides the card in: a quick carry moves nothing, at rest the others make room; one file rewritten")

            // 3. Cmd-Z puts it back, lean included.
            key("z", flags: .command, code: 6)
            await settle()
            try check(ids() == order, "Cmd-Z puts the card back")
            try check(try disk().orderedNotes.map(\.id.uuidString) == order, "the old order is on disk again")
            try check(model.cards[2].lean == lean, "Cmd-Z restores the lean")
            try check(!coordinator.checkUndo(), "nothing more to undo")
            report("PASS Cmd-Z puts the card back, with its lean")

            // 4. Escape while carrying: nothing moved, and the rest of that gesture is ignored.
            let untouched = try records()
            await press(slot(3))
            await carry(from: slot(3), to: gap(after: 5))
            await rest()
            try check(model.drag?.gap == 5, "carrying before Escape: \(model.drag.map { "gap \($0.gap) from \($0.from)" } ?? "no drag")")
            coordinator.checkEscape()
            try check(model.drag == nil && coordinator.phase == .spread, "Escape puts the card down and keeps the spread open")
            await carry(from: gap(after: 5), to: slot(4), steps: 4)
            try check(model.drag == nil, "the gesture that was cancelled does not pick the card up again")
            await release(slot(4))
            await settle()
            try check(ids() == order && model.focus == nil, "Escape mid-drag: nothing moved, nothing opened")
            try check(try records() == untouched, "Escape mid-drag: nothing written")
            report("PASS Escape while carrying puts everything back")

            // 4b. Escape while a card is ready to trade.
            await press(slot(2))
            await carry(from: slot(2), to: slot(4))
            await rest()
            try check(model.drag?.intent == .swap(4) && model.tradeMark?.cardID == order[4] && model.tradeMark?.home == 2,
                      "at rest on a middle, that card is ready and the landing mark is at home: \(String(describing: model.drag?.intent))")
            try check((0..<model.cards.count).allSatisfy { model.place(of: $0) == $0 }, "while ready to trade, no card slides")
            coordinator.checkEscape()
            try check(model.drag == nil && model.tradeMark == nil, "Escape ends the trade cue")
            await release(slot(4))
            await settle()
            try check(ids() == order && model.focus == nil, "Escape while ready to trade: nothing moved, nothing opened")
            try check(try records() == untouched, "Escape while ready to trade: nothing written")
            report("PASS Escape while a card is ready to trade puts everything back")

            // 5. The pinned line is a wall, from both sides, and there is no trade across it.
            await press(slot(3))
            await carry(from: slot(3), to: slot(0))
            await rest()
            try check(model.drag?.gap == 2 && model.drag?.ready == nil && model.tradeMark == nil,
                      "an unpinned card on a pinned card's middle stops at the wall, no trade: \(String(describing: model.drag?.intent))")
            await release(slot(0))
            await settle()
            try check(Array(numbers().prefix(6)) == [1, 2, 4, 3, 5, 6], "it lands first among the unpinned: \(numbers().prefix(6))")
            await press(slot(0))
            await carry(from: slot(0), to: slot(5))
            await rest()
            try check(model.drag?.gap == 1 && model.drag?.ready == nil && model.tradeMark == nil,
                      "a pinned card on an unpinned card's middle stops at the wall, no trade: \(String(describing: model.drag?.intent))")
            await release(slot(5))
            await settle()
            try check(Array(numbers().prefix(6)) == [2, 1, 4, 3, 5, 6], "it lands last among the pinned: \(numbers().prefix(6))")
            try check(model.cards.map(\.pinned) == pinnedBefore, "no card was pinned or unpinned by a drag")
            try check(try disk().orderedNotes.map(\.id.uuidString) == ids(), "both moves are on disk")
            report("PASS the line between pinned stickies and the rest is a wall, and nothing trades across it")

            // 6. Two undos walk back through both moves.
            key("z", flags: .command, code: 6)
            await settle()
            try check(Array(numbers().prefix(6)) == [1, 2, 4, 3, 5, 6], "first Cmd-Z: \(numbers().prefix(6))")
            key("z", flags: .command, code: 6)
            await settle()
            try check(ids() == order, "second Cmd-Z")

            // 6b. In the grid, a plain drop on a card's middle trades the two and leaves the other cards alone.
            let tradeBefore = try records()
            let carriedLean = model.cards[2].lean
            await press(slot(2))
            await carry(from: slot(2), to: slot(5))
            await rest()
            try check(model.drag?.intent == .swap(5) && model.tradeMark?.cardID == order[5], "ready to trade with sample 6")
            await release(slot(5))
            await settle()
            try check(Array(numbers().prefix(6)) == [1, 2, 6, 4, 5, 3], "the two cards traded places: \(numbers().prefix(6))")
            try check(Set(try records().filter { tradeBefore[$0.key] != $0.value }.map(\.key)) == [order[2], order[5]],
                      "the trade rewrote the two cards' files only")
            try check(try disk().orderedNotes.map(\.id.uuidString) == ids(), "the trade is on disk")
            try check(model.cards[2].lean == storedLean(of: order[5], in: tradeBefore), "the card that went home kept its own lean")
            report("PASS a plain drop in the grid trades exactly two cards and rewrites only their two files")

            // 6c. Cmd-Z undoes the trade: both places, and the carried card's lean.
            key("z", flags: .command, code: 6)
            await settle()
            try check(ids() == order, "Cmd-Z undoes the trade: both cards go back")
            try check(try disk().orderedNotes.map(\.id.uuidString) == order, "the old order is on disk again")
            try check(model.cards[2].lean == carriedLean, "Cmd-Z restores the carried card's lean")
            let restored = try disk()
            for id in [order[2], order[5]] {
                let was = try NoteDetails.decode(tradeBefore[id]!), now = restored.notes[UUID(uuidString: id)!]!.details
                try check(now.rank == was.rank && now.lean == was.lean, "Cmd-Z restores both stickies' rank and lean on disk")
            }
            // A quick flick onto a middle still trades: the drop is decided by where the card is.
            await press(slot(2))
            await carry(from: slot(2), to: slot(4), steps: 5)
            await release(slot(4))
            await settle()
            try check(Array(numbers().prefix(6)) == [1, 2, 5, 4, 3, 6], "a flick onto a middle trades: \(numbers().prefix(6))")
            key("z", flags: .command, code: 6)
            await settle()
            try check(ids() == order, "Cmd-Z undoes the flick's trade")
            report("PASS Cmd-Z undoes a trade with both places and the lean; a quick flick onto a middle trades too")

            // 7. The order holds after closing and reopening the spread.
            await press(slot(2))
            await carry(from: slot(2), to: gap(after: 4))
            await release(gap(after: 4))
            await settle()
            let moved = ids()
            try check(Array(numbers().prefix(6)) == [1, 2, 4, 5, 3, 6], "third drag: \(numbers().prefix(6))")
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .idle }) else { throw CheckError.failed("the spread did not close") }
            coordinator.toggleSpread()
            guard await wait({ coordinator.phase == .spread }) else { throw CheckError.failed("the spread did not reopen") }
            try check(ids() == moved, "the order holds after closing and reopening")
            try check(!coordinator.checkUndo(), "a move is not undone after the spread has closed")
            report("PASS the order holds after closing and reopening")

            // 8. Near the bottom edge of a scrolling grid, the board scrolls under the carried card.
            guard count >= 60 else { return }
            guard model.layout.scrolls else {
                report("SKIP edge scrolling: \(count) cards fit this screen without scrolling")
                return
            }
            let start = try records()
            let now = ids()
            await press(slot(3))
            // In the gap beside sample 4's column, so the later rows answer with an open place, not a trade.
            let edge = CGPoint(x: gap(after: 3).x, y: model.screenSize.height - 6)
            await carry(from: slot(3), to: edge)
            try check(model.drag != nil, "carrying to the bottom edge")
            guard await wait({ model.scrollOffset > 300 }) else {
                throw CheckError.failed("the board did not scroll under the card: offset \(model.scrollOffset)")
            }
            let gap = model.drag?.gap ?? -1
            try check(gap > 3 + model.layout.columns, "the gap follows the card onto later rows: gap \(gap)")
            try check(model.renderedIndices.contains(3), "the carried card is still drawn after its slot scrolled away")
            coordinator.checkEscape()
            await release(edge)
            try check(ids() == now, "Escape after edge scrolling: nothing moved")
            try check(try records() == start, "Escape after edge scrolling: nothing written")
            report(String(format: "PASS the board scrolls under a carried card at the edge (scrolled %.0f pt, gap reached place %d)",
                          Double(model.scrollOffset), gap + 1))
        }

        /// The lean a details file holds.
        func storedLean(of id: String, in records: [String: Data]) -> NoteLean? {
            records[id].flatMap { try? NoteDetails.decode($0) }?.lean
        }

        func key(_ text: String, flags: NSEvent.ModifierFlags, code: UInt16, type: NSEvent.EventType = .keyDown) {
            sendKey(text, code: code, to: panel, flags: flags, type: type)
        }

        private func sendKey(_ text: String, code: UInt16, to panel: NSWindow, flags: NSEvent.ModifierFlags = [],
                             type: NSEvent.EventType = .keyDown) {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                               context: nil, characters: text, charactersIgnoringModifiers: text,
                                               isARepeat: false, keyCode: code) else { return }
            NSApp.sendEvent(event)
        }
    }

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let reason) = self { reason } else { nil } }
    }

    private static func wait(_ predicate: @escaping @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw CheckError.failed(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesDragCheck \(line)\n".utf8)) }
    private static func fail(_ reason: String) { report("FAIL \(reason)") }
}
#endif
