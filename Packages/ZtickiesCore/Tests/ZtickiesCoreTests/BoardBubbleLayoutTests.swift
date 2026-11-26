import Testing
@testable import ZtickiesCore

/// Visual pass block 1: which board bubbles show, in the toolbar (room for 6) and on the peek (room for 4).
struct BoardBubbleLayoutTests {
    typealias Item = BoardBubbleLayout.Item

    @Test func oneBoardIsOnlyThatBoard() {
        #expect(BoardBubbleLayout.items(count: 1, selected: 0, capacity: 6) == [.board(0)])
        #expect(BoardBubbleLayout.items(count: 1, selected: nil, capacity: 6) == [.board(0)])
    }

    // The toolbar's row ends with the New Board bubble, so one board still reads as a row of bubbles. It takes
    // none of the room for boards, and no card ever flies to it.
    @Test func theToolbarRowEndsWithNewBoard() {
        #expect(BoardBubbleLayout.items(count: 1, selected: 0, capacity: 6, add: true) == [.board(0), .add])
        #expect(BoardBubbleLayout.items(count: 3, selected: nil, capacity: 6, add: true)
                == [.board(0), .board(1), .board(2), .all, .add])
        let six: [Item] = (0..<6).map { .board($0) } + [.all, .add]
        #expect(BoardBubbleLayout.items(count: 6, selected: 5, capacity: 6, add: true) == six)
        #expect(BoardBubbleLayout.items(count: 8, selected: 7, capacity: 6, add: true)
                == [.board(0), .board(1), .board(2), .board(3), .board(7), .all, .more, .add])
        #expect(BoardBubbleLayout.items(count: 0, selected: nil, capacity: 6, add: true) == [])
        #expect(BoardBubbleLayout.target(forBoard: 1, in: [.board(0), .add]) == nil)
    }

    @Test func boardsThatFitAllShowThenAll() {
        #expect(BoardBubbleLayout.items(count: 3, selected: 1, capacity: 6) == [.board(0), .board(1), .board(2), .all])
        #expect(BoardBubbleLayout.items(count: 3, selected: nil, capacity: 6) == [.board(0), .board(1), .board(2), .all])
    }

    @Test func boardsEqualToCapacityAllShow() {
        let all: [Item] = (0..<6).map { .board($0) } + [.all]
        #expect(BoardBubbleLayout.items(count: 6, selected: 5, capacity: 6) == all)
        #expect(BoardBubbleLayout.items(count: 6, selected: nil, capacity: 6) == all)
    }

    @Test func oneBoardOverCapacityShowsMore() {
        // Seven boards, room for six: the first five, All, More.
        let first: [Item] = (0..<5).map { .board($0) } + [.all, .more]
        #expect(BoardBubbleLayout.items(count: 7, selected: nil, capacity: 6) == first)
        // The open board is at capacity − 2 = 4: it is already among the first five.
        #expect(BoardBubbleLayout.items(count: 7, selected: 4, capacity: 6) == first)
        // At capacity − 1 = 5: the last slot shows it instead of board 4.
        #expect(BoardBubbleLayout.items(count: 7, selected: 5, capacity: 6)
                == [.board(0), .board(1), .board(2), .board(3), .board(5), .all, .more])
        // The last board.
        #expect(BoardBubbleLayout.items(count: 7, selected: 6, capacity: 6)
                == [.board(0), .board(1), .board(2), .board(3), .board(6), .all, .more])
    }

    @Test func thePeekHasRoomForFour() {
        #expect(BoardBubbleLayout.items(count: 4, selected: 3, capacity: 4) == [.board(0), .board(1), .board(2), .board(3), .all])
        #expect(BoardBubbleLayout.items(count: 8, selected: 0, capacity: 4) == [.board(0), .board(1), .board(2), .all, .more])
        #expect(BoardBubbleLayout.items(count: 8, selected: 2, capacity: 4) == [.board(0), .board(1), .board(2), .all, .more])
        #expect(BoardBubbleLayout.items(count: 8, selected: 3, capacity: 4) == [.board(0), .board(1), .board(3), .all, .more])
        #expect(BoardBubbleLayout.items(count: 8, selected: 7, capacity: 4) == [.board(0), .board(1), .board(7), .all, .more])
    }

    // Visual pass block 1: switching workspaces. A card moved to another board flies to that board's bubble,
    // or to More when the board has no bubble.
    @Test func aMovedCardFliesToItsBoardsBubble() {
        let items = BoardBubbleLayout.items(count: 3, selected: 0, capacity: 6)
        #expect(BoardBubbleLayout.target(forBoard: 2, in: items) == .board(2))
        #expect(BoardBubbleLayout.target(forBoard: 1, in: items) == .board(1))
    }

    @Test func aBoardWithNoBubbleSendsTheCardToMore() {
        // Eight boards, room for six: boards 5, 6 and 7 are behind More while board 0 is open.
        let items = BoardBubbleLayout.items(count: 8, selected: 0, capacity: 6)
        #expect(BoardBubbleLayout.target(forBoard: 6, in: items) == .more)
        #expect(BoardBubbleLayout.target(forBoard: 4, in: items) == .board(4))
    }

    @Test func noBubbleAndNoMoreIsNoTarget() {
        #expect(BoardBubbleLayout.target(forBoard: 1, in: [.board(0)]) == nil)
        #expect(BoardBubbleLayout.target(forBoard: 0, in: []) == nil)
    }

    @Test func centresFollowTheWidthsAndTheGap() {
        // A 22 pt bubble, a 60 pt pill, a 22 pt bubble, 6 pt apart.
        #expect(BoardBubbleLayout.centres(widths: [22, 60, 22], gap: 6) == [11, 58, 105])
        #expect(BoardBubbleLayout.centres(widths: [], gap: 6) == [])
        #expect(BoardBubbleLayout.centres(widths: [30], gap: 6) == [15])
    }

    @Test func aBubbleShowsTheNamesFirstCharacterUppercased() {
        #expect(BoardBubbleLayout.letter(for: "shopping") == "S")
        #expect(BoardBubbleLayout.letter(for: "  work") == "W")
        #expect(BoardBubbleLayout.letter(for: "é") == "É")
        #expect(BoardBubbleLayout.letter(for: "👍🏽 good") == "👍🏽")
        #expect(BoardBubbleLayout.letter(for: "") == "•")
        #expect(BoardBubbleLayout.letter(for: "   ") == "•")
    }
}
