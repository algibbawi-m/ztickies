import Foundation
import CoreGraphics

public struct NoteLean: Equatable, Sendable {
    public var offsetX: Double
    public var offsetY: Double
    public var tiltDegrees: Double
    public var unknownFields: [String: JSONValue]

    public init(offsetX: Double, offsetY: Double, tiltDegrees: Double,
                unknownFields: [String: JSONValue] = [:]) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.tiltDegrees = tiltDegrees
        self.unknownFields = unknownFields
    }

    public static func initial(for id: UUID) -> NoteLean {
        // FNV-1a over the UUID's ordered 16 bytes is fixed; Swift.Hasher changes each launch.
        var bytes = id.uuid
        let seed = withUnsafeBytes(of: &bytes) { buffer in
            buffer.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        }
        return NoteLean(offsetX: 0, offsetY: 0, tiltDegrees: PaperTilt.degrees(seed: seed))
    }

    /// Stored offsets are fractions, so the pose survives a different card size or screen.
    public func center(in slot: CGRect) -> CGPoint {
        CGPoint(x: slot.midX + offsetX * slot.width, y: slot.midY + offsetY * slot.height)
    }

    init(json: JSONValue) throws {
        guard case .object(var object) = json,
              let x = object.removeValue(forKey: "offsetX")?.double,
              let y = object.removeValue(forKey: "offsetY")?.double,
              let tilt = object.removeValue(forKey: "tiltDegrees")?.double,
              x.isFinite, y.isFinite, tilt.isFinite else { throw NoteStoreError.invalidDetails }
        self.init(offsetX: x, offsetY: y, tiltDegrees: tilt, unknownFields: object)
    }

    func jsonValue() throws -> JSONValue {
        guard offsetX.isFinite, offsetY.isFinite, tiltDegrees.isFinite else { throw NoteStoreError.invalidDetails }
        var object = unknownFields
        // Swift's shortest Double spelling round-trips the stored pose exactly.
        object["offsetX"] = .number(String(offsetX))
        object["offsetY"] = .number(String(offsetY))
        object["tiltDegrees"] = .number(String(tiltDegrees))
        return .object(object)
    }
}
