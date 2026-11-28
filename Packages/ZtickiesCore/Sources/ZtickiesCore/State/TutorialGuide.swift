import Foundation

/// The first-launch walkthrough, as rules with no window: which step the owner is on, and what moves it on.
/// Every step waits for the owner to do the real thing; nothing here is timed.
public struct TutorialGuide: Equatable, Sendable {
    public enum Step: Sendable, Equatable {
        /// Bring Ztickies out: by hover when hover is on, otherwise by the shortcut.
        case reach
        /// Make a new sticky.
        case make
        /// Write in it, then leave it.
        case write
        /// Put the stickies away.
        case putAway
        /// Dictate a line with a spoken command.
        case dictate
        /// Bring them back with the shortcut.
        case shortcut
    }

    /// What is on screen.
    public enum Surface: Sendable, Equatable { case none, peek, spread }

    public enum Event: Sendable, Equatable {
        case surface(Surface)
        /// A sticky opened to be written in. `new`: it was made just now.
        case focusBegan(new: Bool)
        /// The open sticky was left. `wrote`: it holds text, so it was kept.
        case focusEnded(wrote: Bool)
        /// The open-Ztickies shortcut was pressed.
        case shortcutUsed
        /// A dictation was saved and written to a sticky.
        case dictated
        /// The owner chose to pass over the dictation step: the microphone is off, or it is no place to speak.
        case dictationSkipped
        // "More to try" (visual pass block 7): heard only while the extras are live.
        /// A board was made.
        case boardMade
        /// Another board was opened.
        case boardOpened
        /// A sticky was left holding a hashtag.
        case tagWritten
        /// A tag filter was chosen.
        case tagFiltered
        /// A sticky was marked Done.
        case markedDone
        case newStickyAtPointer(UUID)
        case floatingStickyTyped(UUID)
        case pinnedToScreen(UUID)
        case putAwayFromScreen(UUID)
    }

    /// "More to try": optional practice after the basics, or from the start on a replay.
    public enum Extra: Sendable, Equatable, CaseIterable { case boards, hashtags, done, newStickyAtPointer, pinToScreen }
    /// `second`: the first half is done and the row says what comes next.
    public enum ExtraStage: Sendable, Equatable { case first, second, ticked }

    public let steps: [Step]
    /// How many steps are done. Equal to `steps.count` when the walkthrough is complete.
    public private(set) var done = 0
    public private(set) var surface: Surface = .none
    /// The dictation step was passed over, not done: it is behind the owner, with no tick.
    public private(set) var skippedDictation = false
    /// True when the first step is done with the shortcut, because hover is off.
    public let reachesByShortcut: Bool
    /// A replay: the extras show and tick from the start, not only after the six steps.
    public let extrasFromStart: Bool
    /// Each extra's stage, in `Extra.allCases` order.
    public private(set) var extraStages: [ExtraStage] = Extra.allCases.map { _ in .first }
    private var floatingPractice: UUID?
    private var pinnedPractice: UUID?

    public var current: Step? { done < steps.count ? steps[done] : nil }
    public var isComplete: Bool { done >= steps.count }
    /// The extras are shown and their events count.
    public var extrasLive: Bool { extrasFromStart || isComplete }
    public func stage(_ extra: Extra) -> ExtraStage { extraStages[Extra.allCases.firstIndex(of: extra)!] }
    /// How many extras are not ticked yet.
    public var extrasLeft: Int { extraStages.filter { $0 != .ticked }.count }
    /// The walkthrough teaches a dictation and is near that step: the voice model should get ready now, so the
    /// dictation step can be done when it comes.
    public var needsVoiceModel: Bool {
        guard steps.contains(.dictate), let current else { return false }
        return current == .write || current == .putAway || current == .dictate
    }

    /// - hover: "Open on hover" is on. - shortcut: the open-Ztickies shortcut is set.
    /// - dictation: a dictation can be started now, so the walkthrough teaches one.
    /// - extrasFromStart: a replay, so the extras are live from the start.
    public init(hover: Bool, shortcut: Bool, dictation: Bool = false, extrasFromStart: Bool = false) {
        reachesByShortcut = !hover && shortcut
        self.extrasFromStart = extrasFromStart
        var steps: [Step] = [.reach, .make, .write, .putAway]
        // With the stickies away a dictation makes a sticky of its own, apart from the practice one.
        if dictation { steps.append(.dictate) }
        // With hover off the shortcut is how the walkthrough starts, so it is not taught again at the end.
        if hover && shortcut { steps.append(.shortcut) }
        self.steps = steps
    }

    public mutating func handle(_ event: Event) {
        if case .surface(let now) = event { surface = now }
        if handleExtra(event) { return }
        guard let step = current else { return }
        switch (step, event) {
        case (.reach, .surface(.peek)), (.reach, .surface(.spread)):
            done += 1
        case (.reach, .focusBegan(new: true)):
            // The new-sticky shortcut does the first two steps at once.
            done += 2
        case (.make, .focusBegan(new: true)):
            done += 1
        case (.write, .focusEnded(wrote: true)):
            done += 1
        case (.write, .focusEnded(wrote: false)):
            // An empty new sticky leaves nothing behind, so there is one to make again.
            done -= 1
        case (.putAway, .surface(.none)):
            done += 1
        case (.dictate, .dictated):
            done += 1
        case (.dictate, .dictationSkipped):
            // It is the one step that can be out of reach, and the last page must not be.
            skippedDictation = true
            done += 1
        case (.shortcut, .shortcutUsed):
            done += 1
        default:
            break
        }
    }

    /// An extra's event: true when it was one, whether or not it changed anything. Before the extras are live it
    /// changes nothing. It never touches the six steps.
    private mutating func handleExtra(_ event: Event) -> Bool {
        let change: (Extra, from: [ExtraStage], to: ExtraStage)
        switch event {
        case .boardMade: change = (.boards, [.first], .second)
        case .boardOpened: change = (.boards, [.second], .ticked)
        case .tagWritten: change = (.hashtags, [.first], .second)
        // A replay may already have tags, so choosing one ticks the row from either stage.
        case .tagFiltered: change = (.hashtags, [.first, .second], .ticked)
        case .markedDone: change = (.done, [.first], .ticked)
        case .newStickyAtPointer(let id):
            guard extrasLive, surface == .none, stage(.newStickyAtPointer) != .ticked else { return true }
            floatingPractice = id
            change = (.newStickyAtPointer, [.first], .second)
        case .floatingStickyTyped(let id):
            guard floatingPractice == id else { return true }
            floatingPractice = nil
            change = (.newStickyAtPointer, [.second], .ticked)
        case .pinnedToScreen(let id):
            guard extrasLive, stage(.pinToScreen) != .ticked else { return true }
            pinnedPractice = id
            change = (.pinToScreen, [.first], .second)
        case .putAwayFromScreen(let id):
            guard pinnedPractice == id else { return true }
            pinnedPractice = nil
            change = (.pinToScreen, [.second], .ticked)
        default: return false
        }
        guard extrasLive, let index = Extra.allCases.firstIndex(of: change.0),
              change.from.contains(extraStages[index]) else { return true }
        extraStages[index] = change.to
        return true
    }
}
