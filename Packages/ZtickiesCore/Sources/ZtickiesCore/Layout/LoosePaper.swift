import Foundation

/// The Loose paper setting (SPATIAL.md 3): how much of a sticky's stored lean is drawn.
/// The lean in the notes folder is never changed by it, so the setting can differ on each Mac.
public enum LoosePaper: String, CaseIterable, Sendable {
    case off, aLittle, aLot

    /// "A lot" reaches ±4° from the stored ±2.5°.
    public var tiltFactor: Double {
        switch self {
        case .off: 0
        case .aLittle: 1
        case .aLot: 1.6
        }
    }

    /// "A lot" reaches ±12 pt at a 232 pt card from the stored ±3.5 % (about 8 pt).
    public var offsetFactor: Double {
        switch self {
        case .off: 0
        case .aLittle: 1
        case .aLot: 12 / (232 * PaperTilt.maximumOffset)
        }
    }

    /// The lean as this setting draws it.
    public func drawn(_ lean: NoteLean) -> NoteLean {
        guard self != .aLittle else { return lean }
        return NoteLean(offsetX: lean.offsetX * offsetFactor, offsetY: lean.offsetY * offsetFactor,
                        tiltDegrees: lean.tiltDegrees * tiltFactor, unknownFields: lean.unknownFields)
    }
}
