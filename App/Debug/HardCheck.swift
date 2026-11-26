#if DEBUG
import AppKit
import ZtickiesCore

/// An isolated M15 check: the app with 500 stickies, at rest, and through sleep and a change of screens.
/// Launch with `-ZtickiesHardCheck YES`. It uses made-up stickies in a temporary folder.
/// Sleep and a change of screens are sent as the system's own notices; the lid and the cable are not moved.
/// Not covered here: a real sleep and wake, a real monitor plugged in or out, and Activity Monitor's own figure.
@MainActor
enum HardCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "ZtickiesHardCheck") }
    private static let count = 500

    static func makeStoreIfRequested() throws -> NoteStore? {
        guard isRequested else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("M15-\(UUID().uuidString)")
        let layout = FileLayout(applicationSupport: root, development: true)
        let writer = try NoteStore(layout: layout)
        var start = ProcessInfo.processInfo.systemUptime
        let long = (1...40).map { "Line \($0) of a long made-up sticky that runs well past the card." }.joined(separator: "\n")
        var made: [Note] = []
        for index in (1...count).reversed() {
            var text = "Hard sample \(index)\n"
            if index % 7 == 0 { text += long }
            else if index % 5 == 0 { text += "☑ done\n☐ to do\n• a point\n1. first\n2. second" }
            else if index % 11 == 0 { text += "قائمة السوق\nحليب وخبز وزيتون" }
            else { text += "A short made-up note. #\(index % 2 == 0 ? "work" : "home")" }
            made.append(try writer.create(text: text, color: NoteColor.allCases[index % NoteColor.allCases.count]))
        }
        for note in made.suffix(6) {
            var details = note.details
            details.pinned = true
            try writer.saveDetails(id: note.id, details: details)
        }
        report(String(format: "isolated fixture: %d stickies written in %.2f s; existing notes and settings untouched",
                      count, ProcessInfo.processInfo.systemUptime - start))

        // What a launch does: a new store reads the folder.
        let store = try NoteStore(layout: layout)
        start = ProcessInfo.processInfo.systemUptime
        try store.load()
        let seconds = ProcessInfo.processInfo.systemUptime - start
        let ranks = store.notes.values.map(\.details.rank)
        let loaded = store.notes.count == count && store.issues.isEmpty
        // PLAN.md 5: "A few thousand small files load in well under a second."
        report(String(format: "%@ a fresh start reads %d stickies in %.3f s (limit 1 s), %d could not be read",
                      loaded && seconds < 1 ? "PASS" : "FAIL", store.notes.count, seconds, store.issues.count))
        report("\(Set(ranks).count == count ? "PASS" : "FAIL") every sticky has a rank of its own; the longest is \(ranks.map(\.count).max() ?? 0) characters")
        return store
    }

    static func runIfRequested(_ coordinator: OverlayCoordinator, store: NoteStore?) {
        guard isRequested, let store else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            do {
                try await Run(coordinator: coordinator, store: store).all()
                report("PASS M15 hardening; a real sleep and wake, a real monitor plugged in or out, and Activity Monitor's figure remain manual")
            } catch { report("FAIL \(error.localizedDescription)") }
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private struct Run {
        let coordinator: OverlayCoordinator
        let store: NoteStore

        var model: SpreadModel? { coordinator.checkSpreadModel }
        func settle(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

        func open() async throws -> TimeInterval {
            let start = now
            coordinator.toggleSpread()
            try await until({ coordinator.phase == .spread && coordinator.checkSpreadModel?.isAnimating == false },
                            "the stickies did not open")
            return now - start
        }

        func close() async throws {
            coordinator.toggleSpread()
            try await until({ coordinator.phase == .idle }, "the stickies did not close")
        }

        /// Opens the first card and types a marker into it. Nothing is flushed by the check itself.
        func type(_ marker: String) async throws {
            coordinator.checkFocus(0)
            try await until({ coordinator.phase == .focus && coordinator.checkEditor != nil }, "the first card did not open")
            try await until({ coordinator.checkEditor?.window?.firstResponder === coordinator.checkEditor },
                            "the open sticky did not take the keyboard")
            coordinator.checkEditor?.insertText(marker, replacementRange: NSRange(location: 0, length: 0))
        }

        /// What a fresh start would read from the folder.
        func onDisk(_ marker: String) throws -> Bool {
            let fresh = try NoteStore(layout: store.layout)
            try fresh.load()
            return fresh.notes.values.contains { $0.plainText.contains(marker) }
        }

        func all() async throws {
            let atRest = footprint()

            // Opening, and how much of the 500 is drawn.
            var frames: [String] = []
            FrameMeter.shared.onReport = { frames.append($0.text) }
            let seconds = try await open()
            guard let model else { throw Failure("no spread") }
            try check(model.cards.count == count, "the spread shows \(model.cards.count) cards, not \(count)")
            let drawn = model.renderedIndices.count
            try check(drawn < count / 2, "\(drawn) of \(count) cards are drawn at once; only those in view should be")
            report(String(format: "PASS %d stickies open in %.2f s; %d cards are drawn, the rest wait for the scroll", count, seconds, drawn))
            for line in frames { report("NOTE \(line)") }
            FrameMeter.shared.onReport = nil

            // The far end and back.
            model.reveal(count - 1)
            try await until({ model.renderedIndices.contains(count - 1) }, "the last card is not drawn after a scroll to the end")
            model.reveal(0)
            try await until({ model.renderedIndices.contains(0) }, "the first card is not drawn after a scroll back")
            report("PASS the last card and the first card are drawn after a scroll to each end")

            // Search over all of them.
            guard let panel = coordinator.checkSpreadPanel, let field = coordinator.checkSearchField else { throw Failure("no search field") }
            panel.makeFirstResponder(field)
            guard let typing = field.currentEditor() as? NSTextView else { throw Failure("the search field has no editor") }
            var start = now
            typing.insertText("sample 250", replacementRange: typing.selectedRange())
            try await until({ model.cards.count == 1 }, "a search for one sticky's title shows \(model.cards.count) cards")
            let found = now - start
            try check(model.cards[0].title == "Hard sample 250", "the search found \(model.cards[0].title)")
            typing.selectAll(nil)
            typing.insertText("#work", replacementRange: typing.selectedRange())
            try await until({ model.cards.count > 1 && model.cards.count < count }, "a search for a tag shows \(model.cards.count) cards")
            let tagged = model.cards.count
            typing.selectAll(nil)
            start = now
            typing.insertText("", replacementRange: typing.selectedRange())
            try await until({ model.cards.count == count }, "clearing the search shows \(model.cards.count) cards")
            report(String(format: "PASS search over %d stickies: one title found in %.2f s, #work shows %d, clearing shows all again in %.2f s",
                          count, found, tagged, now - start))
            panel.makeFirstResponder(nil)
            await settle(400)

            // Sleep, while a sticky is open with words that are not saved yet.
            try await type("typed before sleep ")
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            try await until({ coordinator.phase == .idle }, "the stickies stayed open when the Mac went to sleep")
            try check(try onDisk("typed before sleep"), "words typed just before sleep are not in the notes folder")
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            await settle(300)
            _ = try await open()
            try check(coordinator.checkSpreadModel?.cards.count == count, "after wake the spread shows \(coordinator.checkSpreadModel?.cards.count ?? -1) cards")
            report("PASS going to sleep with a sticky open saves its words and puts the stickies away; after wake they open again")

            // A screen is added, removed or resized, again with unsaved words.
            try await type("typed before the screens changed ")
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
            try await until({ coordinator.phase == .idle }, "the stickies stayed open when the screens changed")
            try check(try onDisk("typed before the screens changed"), "words typed just before a change of screens are not in the notes folder")
            try check(coordinator.checkPeek != nil, "no shelf was built for the main screen after the change")
            coordinator.checkHover(hint: false)
            try await until({ coordinator.phase != .idle }, "a hover does nothing after the screens changed")
            coordinator.close()
            try await until({ coordinator.phase == .idle }, "the shelf did not close")
            await settle(300)
            _ = try await open()
            try await close()
            report("PASS a change of screens with a sticky open saves its words and puts the stickies away; the hover and the shortcut work after it")

            // Opening and closing many times must not keep taking memory.
            var marks: [Double] = []
            for _ in 1...10 {
                _ = try await open()
                await settle(200)
                try await close()
                await settle(400)
                marks.append(footprint())
            }
            let kept = CardSnapshot.checkCount
            try check(kept <= model.renderedIndices.count, "\(kept) card pictures are kept with the stickies away; only the first screenful should be")
            let growth = marks[9] - marks[1]
            // My call: 20 MB over eight cycles is far above noise and far below a leak of the card pictures.
            try check(growth < 20, String(format: "memory grew %.0f MB between the second and the tenth opening", growth))
            report(String(format: "PASS memory: %.0f MB at rest before the first opening, %.0f MB after the second, %.0f MB after the tenth (grew %.1f MB; limit 20); %d card pictures kept",
                          atRest, marks[1], marks[9], growth, kept))

            // At rest, with the stickies away: PLAN.md's done check asks for about 0% CPU.
            await settle(3000)
            let before = cpuSeconds()
            start = now
            try? await Task.sleep(for: .seconds(10))
            let share = (cpuSeconds() - before) / (now - start) * 100
            try check(share < 1, String(format: "at rest the app used %.2f%% of one core over 10 s", share))
            report(String(format: "PASS at rest for 10 s the app used %.2f%% of one core (limit 1%%), %.0f MB of memory", share, footprint()))
        }
    }

    /// The figure Activity Monitor shows as "Memory", in MB.
    private static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// Processor time this app has used so far, all threads, in seconds.
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    private static func until(_ predicate: @escaping @MainActor () -> Bool, _ reason: @autoclosure () -> String) async throws {
        for _ in 0..<400 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        if !predicate() { throw Failure(reason()) }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw Failure(reason) }
    }

    private static func report(_ line: String) { FileHandle.standardError.write(Data("ZtickiesHardCheck \(line)\n".utf8)) }
}
#endif
