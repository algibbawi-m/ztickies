import Foundation

/// How loud the speaker is, for the listening drop's bars (v2 dictation plan). Pure arithmetic, so the audio
/// thread can call it: no allocation, no state.
public enum Loudness {
    /// The level at and below which the bars rest: quiet room noise.
    private static let floorDecibels: Float = -50

    /// The root mean square of one buffer's samples, 0 for an empty buffer.
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        return (sum / Float(samples.count)).squareRoot()
    }

    /// The RMS as a level from 0 (silence, -50 dB and below) to 1 (full scale), even in decibels between.
    public static func level(rms: Float) -> Double {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return Double(min(1, max(0, (decibels - floorDecibels) / -floorDecibels)))
    }

    /// One step of the shown level toward a new one: it rises with the time constant `rise` and falls with
    /// `fall`, so the bars jump with a word and settle slowly after it.
    public static func smoothed(_ previous: Double, toward target: Double, after seconds: TimeInterval,
                                rise: TimeInterval, fall: TimeInterval) -> Double {
        guard seconds > 0 else { return previous }
        let constant = target > previous ? rise : fall
        guard constant > 0 else { return target }
        return previous + (target - previous) * (1 - exp(-seconds / constant))
    }
}
