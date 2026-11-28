import CoreGraphics
import Foundation
import ZtickiesCore

enum KeepOnScreenAnchor {
    case card(CGRect)
    case release(CGPoint)
}

/// What a card's right-click menu and the format bar can ask for (DESIGN.md 7.5, 8.5).
enum CardAction {
    case togglePin, pinToScreen, keepOnScreen, putAwayFromScreen, duplicate, copy
    case markDone, restoreDone, deleteDone
    case remind(CGRect?)
    case color(NoteColor)
    case moveToBoard(UUID)
    /// One sticky to a file the owner names, or to the Mac's share menu (M12).
    case export(ExportFormat)
    case share
    /// One place earlier or later in My order: the VoiceOver actions (SPATIAL.md 4.3).
    case move(later: Bool)
}

/// What the shoe's search field and its two menus can ask for (DESIGN.md 7.2, SPATIAL.md 4.2).
enum FindAction {
    case query(String)
    /// A tag's key, or nil for all stickies.
    case tag(String?)
    case arrange(NoteArrangement)
    /// A command, not a view: My order is rewritten by date once.
    case arrangeByDate
    case straighten
    case showDone, showActive
}

/// What the spread opens with when it is opened from the peek (DESIGN.md 6, Clicks).
enum SpreadOpening: Equatable {
    /// A mini was clicked: that sticky goes straight into Focus.
    case card(String)
    /// The floating editor's Remind Me button opens that sticky and the existing reminder form.
    case reminder(UUID)
    /// The + was clicked: a new sticky comes out of the shoe into Focus.
    case new
}
