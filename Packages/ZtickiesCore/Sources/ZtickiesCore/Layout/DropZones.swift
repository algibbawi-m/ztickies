import CoreGraphics
import Foundation

/// What a drop would do now (SPATIAL.md 4.5).
public enum DropIntent: Equatable, Sendable {
    /// Back where it came from: only the lean changes.
    case stay
    /// The group's first card takes this place in the order; the cards between make room.
    case insert(Int)
    /// The carried card trades places with the card at this index. Nothing else moves.
    case swap(Int)
}

/// The numbers of swap on drop, as fractions of a card's side and in pt/s (DESIGN.md 14).
public struct DropRule: Equatable, Sendable {
    /// The middle of a card runs this far each way from its centre: a drop there trades.
    public var middle: Double
    /// An answer is kept until the card's centre is this far outside its zone.
    public var keep: Double
    /// Faster than this, the board holds its last answer.
    public var answerSpeed: Double

    public init(middle: Double, keep: Double, answerSpeed: Double) {
        self.middle = middle
        self.keep = keep
        self.answerSpeed = answerSpeed
    }
}

/// The board as it was when a card was picked up, cut into middles and gaps (SPATIAL.md 4.5).
/// Worked out from the slot rectangles alone: a row is the slots with the same centre height, a gap between
/// two neighbours in a row is the space between their middles, and the gap after a row's last card is the
/// same place in the order as the gap before the next row's first. Rows may read right to left.
public struct DropZones: Sendable {
    struct Row: Sendable {
        /// The row's band: half-way to the rows above and below, open at the top and bottom of the board.
        var top: CGFloat
        var bottom: CGFloat
        /// +1 when the order reads left to right, -1 right to left. Positions along a row are `sign × x`.
        var sign: CGFloat
        /// The cards in this row, in order, with their centres along the row and their middles' half-widths.
        var cards: [Int]
        var centres: [CGFloat]
        var halves: [CGFloat]
    }

    /// One piece of a zone: a stretch of one row.
    struct Box {
        var row: Int
        var low: CGFloat
        var high: CGFloat
    }

    enum Zone: Equatable {
        /// The middle of a card; `after` is true on the later side of its centre.
        case middle(Int, after: Bool)
        /// The gap before this card in the order (the count of cards: after the last).
        case gap(Int)
    }

    let rows: [Row]
    private let bounds: CGRect
    let count: Int
    /// Where each card is: its row, and its place in that row.
    let rowOf: [Int]
    let columnOf: [Int]
    /// A card's side, for the keep margin.
    let side: CGFloat

    /// The centre decides whether the card is clear of the grid. Use the actual release point to place the paper.
    /// Centre and slots use scroll coordinates. The pointer, board and toolbar use viewport coordinates.
    public func tearOff(centre: CGPoint, pointer: CGPoint, board: CGRect, toolbar: CGRect,
                        margin: CGFloat, canRearrange: Bool) -> CGPoint? {
        guard canRearrange, !bounds.isNull, board.contains(pointer), !toolbar.contains(pointer) else { return nil }
        let x = max(bounds.minX - centre.x, centre.x - bounds.maxX)
        let y = max(bounds.minY - centre.y, centre.y - bounds.maxY)
        return max(x, y) > margin ? pointer : nil
    }

    public init(slots: [CGRect], middle: Double) {
        count = slots.count
        bounds = slots.reduce(CGRect.null) { $0.union($1) }
        side = slots.first.map { max($0.width, 1) } ?? 1
        // Slots in one row share a centre height; a fraction of a point apart is the same row.
        var lines: [(y: CGFloat, cards: [Int])] = []
        for (index, slot) in slots.enumerated() {
            if let line = lines.firstIndex(where: { abs($0.y - slot.midY) < 0.5 }) {
                lines[line].cards.append(index)
            } else {
                lines.append((slot.midY, [index]))
            }
        }
        lines.sort { $0.y < $1.y }
        // A row of one card takes the direction of the others.
        let reading: CGFloat = lines.first { $0.cards.count > 1 }
            .map { slots[$0.cards[1]].midX >= slots[$0.cards[0]].midX ? 1 : -1 } ?? 1
        var rows: [Row] = []
        var rowOf = Array(repeating: 0, count: slots.count)
        var columnOf = Array(repeating: 0, count: slots.count)
        for (number, line) in lines.enumerated() {
            let top = number == 0 ? -.infinity : (lines[number - 1].y + line.y) / 2
            let bottom = number == lines.count - 1 ? .infinity : (line.y + lines[number + 1].y) / 2
            let sign: CGFloat = line.cards.count > 1
                ? (slots[line.cards[1]].midX >= slots[line.cards[0]].midX ? 1 : -1) : reading
            for (column, card) in line.cards.enumerated() {
                rowOf[card] = number
                columnOf[card] = column
            }
            rows.append(Row(top: top, bottom: bottom, sign: sign, cards: line.cards,
                            centres: line.cards.map { sign * slots[$0].midX },
                            halves: line.cards.map { slots[$0].width * CGFloat(middle) }))
        }
        self.rows = rows
        self.rowOf = rowOf
        self.columnOf = columnOf
    }

    private func row(at y: CGFloat) -> Int? {
        rows.firstIndex { y >= $0.top && y < $0.bottom } ?? (rows.isEmpty ? nil : rows.count - 1)
    }

    /// The zone a point is in. Edges of a middle belong to the middle.
    func zone(at point: CGPoint) -> Zone? {
        guard let number = row(at: point.y) else { return nil }
        let row = rows[number]
        let along = row.sign * point.x
        for (column, card) in row.cards.enumerated() {
            let centre = row.centres[column], half = row.halves[column]
            if along < centre - half { return .gap(card) }
            if along <= centre + half { return .middle(card, after: along >= centre) }
        }
        return .gap((row.cards.last ?? -1) + 1)
    }

    /// Where a zone is on the board: one stretch of a row, or two for the gap between rows.
    func boxes(of zone: Zone) -> [Box] {
        switch zone {
        case .middle(let card, _):
            guard rowOf.indices.contains(card) else { return [] }
            let row = rows[rowOf[card]], column = columnOf[card]
            return [Box(row: rowOf[card], low: row.centres[column] - row.halves[column],
                        high: row.centres[column] + row.halves[column])]
        case .gap(let card):
            var boxes: [Box] = []
            let before = card - 1
            if rowOf.indices.contains(before), rowOf.indices.contains(card), rowOf[before] == rowOf[card] {
                let row = rows[rowOf[card]], a = columnOf[before], b = columnOf[card]
                return [Box(row: rowOf[card], low: row.centres[a] + row.halves[a], high: row.centres[b] - row.halves[b])]
            }
            if rowOf.indices.contains(before) {
                let row = rows[rowOf[before]], a = columnOf[before]
                boxes.append(Box(row: rowOf[before], low: row.centres[a] + row.halves[a], high: .infinity))
            }
            if rowOf.indices.contains(card) {
                let row = rows[rowOf[card]], b = columnOf[card]
                boxes.append(Box(row: rowOf[card], low: -.infinity, high: row.centres[b] - row.halves[b]))
            }
            return boxes
        }
    }

    /// True when the point is within `margin` of any of the boxes.
    func reaches(_ boxes: [Box], _ point: CGPoint, margin: CGFloat) -> Bool {
        boxes.contains { box in
            let row = rows[box.row]
            let along = row.sign * point.x
            return point.y >= row.top - margin && point.y <= row.bottom + margin
                && along >= box.low - margin && along <= box.high + margin
        }
    }
}

extension Rearrange {
    /// What a drop would do with the carried card's centre at `carried` (SPATIAL.md 4.5).
    /// - current: the answer the board shows now. It is held while the card moves faster than the rule's
    ///   speed, and kept until the centre is the keep margin outside its zone. While a place is open, the open
    ///   place counts as part of its gap.
    /// - zones: the board as it was at pick-up. `moving` is the group; v1 always carries one card, and only a
    ///   single card trades. `range` is where the group's first card may go (the pinned wall).
    /// - mayTrade: asked about the carried card and the card under it. A middle that may not trade acts as
    ///   the nearer of its two gaps.
    public static func intent(current: DropIntent, carried: CGPoint, zones: DropZones, moving: [Int],
                              range: ClosedRange<Int>, speed: Double, rule: DropRule,
                              mayTrade: (Int, Int) -> Bool) -> DropIntent {
        guard let home = moving.first, zones.count > 0 else { return current }
        if speed > rule.answerSpeed { return current }
        guard let zone = zones.zone(at: carried) else { return current }
        let board = Board(zones: zones, moving: moving, range: range)
        let answer: DropIntent
        switch zone {
        case .gap(let card):
            answer = board.intent(gap: card)
        case .middle(let card, let after):
            if moving.contains(card) {
                answer = .stay
            } else if moving.count == 1, mayTrade(home, card) {
                answer = .swap(card)
            } else {
                answer = board.intent(gap: after ? card + 1 : card)
            }
        }
        guard answer != current else { return current }
        let margin = CGFloat(rule.keep) * zones.side
        return zones.reaches(board.boxes(of: current), carried, margin: margin) ? current : answer
    }

    /// The drop is decided by where the card's centre is, as if the pointer were at rest (SPATIAL.md 4.5).
    public static func dropIntent(current: DropIntent, carried: CGPoint, zones: DropZones, moving: [Int],
                                  range: ClosedRange<Int>, rule: DropRule, mayTrade: (Int, Int) -> Bool) -> DropIntent {
        intent(current: current, carried: carried, zones: zones, moving: moving, range: range, speed: 0, rule: rule,
               mayTrade: mayTrade)
    }

    /// The place each card is drawn at while the board shows `intent`. A card ready to trade keeps its own
    /// place until the drop: only the cards that make room for an open place move.
    public static func places(count: Int, moving: [Int], intent: DropIntent) -> [Int] {
        if case .insert(let place) = intent { return places(count: count, moving: moving, gap: place) }
        return Array(0..<max(0, count))
    }

    /// v1's answer to "may these two trade?" (SPATIAL.md 8, item 7): when both are on the same side of the
    /// pinned line. Strings will add "and on the same string, or both on none".
    public static func sameSide(pinned: [Bool]) -> (Int, Int) -> Bool {
        { a, b in pinned.indices.contains(a) && pinned.indices.contains(b) && pinned[a] == pinned[b] }
    }

    /// The order's places and the zones that lead to them.
    private struct Board {
        let zones: DropZones
        let moving: [Int]
        let range: ClosedRange<Int>

        /// The place the group's first card would take in the gap before `card`, before the wall.
        func place(gap card: Int) -> Int { card - moving.filter { $0 < card }.count }
        var home: Int { place(gap: moving.first ?? 0) }

        func intent(gap card: Int) -> DropIntent {
            let place = min(max(place(gap: card), range.lowerBound), range.upperBound)
            return place == home ? .stay : .insert(place)
        }

        /// Where an answer lives on the board, for the keep margin.
        func boxes(of intent: DropIntent) -> [DropZones.Box] {
            let gaps = 0...zones.count
            switch intent {
            case .stay:
                return gaps.filter { place(gap: $0) == home }.flatMap { zones.boxes(of: .gap($0)) }
                    + moving.flatMap { zones.boxes(of: .middle($0, after: false)) }
            case .insert(let open):
                // The gap that opened this place, and the open place itself.
                return gaps.filter { place(gap: $0) == open }.flatMap { zones.boxes(of: .gap($0)) }
                    + zones.boxes(of: .middle(open, after: false))
            case .swap(let card):
                return zones.boxes(of: .middle(card, after: false))
            }
        }
    }
}
