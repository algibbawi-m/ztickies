import CoreGraphics
import Testing
@testable import ZtickiesCore

/// Visual pass block 6: search marks. The board tag on a match from another board, and the search field's words.
struct SearchMarksTests {
    // The whole tag (14 pt circle, 5 pt gap, the name) is never wider than 60 % of the card's side.
    @Test func theTagsNameLeavesRoomForTheCircleAndTheGap() {
        #expect(BoardTagLayout.nameWidth(cardSide: 180, share: 0.6, badge: 14, gap: 5) == 89)
        #expect(BoardTagLayout.nameWidth(cardSide: 220, share: 0.6, badge: 14, gap: 5) == 113)
    }

    @Test func aCardTooSmallForTheTagGivesTheNameNoRoom() {
        #expect(BoardTagLayout.nameWidth(cardSide: 20, share: 0.6, badge: 14, gap: 5) == 0)
    }

    // "Search all" when more than one board or a done sticky exists, else "Search".
    @Test func theFieldSaysEveryBoardWhenThereIsMoreThanOnePlaceToLook() {
        #expect(SearchPrompt.placeholder(boards: 1, done: 0) == "Search")
        #expect(SearchPrompt.placeholder(boards: 0, done: 0) == "Search")
        #expect(SearchPrompt.placeholder(boards: 2, done: 0) == "Search all")
        #expect(SearchPrompt.placeholder(boards: 1, done: 1) == "Search all")
    }
}
