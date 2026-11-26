import Foundation
import Testing
@testable import ZtickiesCore

/// How loud the speaker is, for the listening drop's bars: the level of one buffer, and the level smoothed.
@Suite struct LoudnessTests {
    private func rms(_ samples: [Float]) -> Float { samples.withUnsafeBufferPointer { Loudness.rms($0) } }

    @Test func rmsOfABuffer() {
        #expect(rms([]) == 0)
        #expect(rms([1, -1, 1, -1]) == 1)
        #expect(abs(rms([0.5, -0.5, 0.5, -0.5]) - 0.5) < 1e-6)
    }

    @Test func levelRunsFromSilenceToFullScale() {
        #expect(Loudness.level(rms: 0) == 0)
        #expect(Loudness.level(rms: 1) == 1)
        #expect(Loudness.level(rms: 2) == 1)
        // -50 dB and below is silence; -30 dB is two fifths of the way up.
        #expect(Loudness.level(rms: 0.002) == 0)
        #expect(abs(Loudness.level(rms: Float(pow(10, -30.0 / 20))) - 0.4) < 1e-3)
    }

    @Test func smoothingRisesFastAndFallsSlowly() {
        let up = Loudness.smoothed(0, toward: 1, after: 0.05, rise: 0.05, fall: 0.25)
        #expect(abs(up - (1 - exp(-1))) < 1e-9)
        let down = Loudness.smoothed(1, toward: 0, after: 0.25, rise: 0.05, fall: 0.25)
        #expect(abs(down - exp(-1)) < 1e-9)
        // The same short step moves the level more on the way up than on the way down.
        let quickUp = Loudness.smoothed(0, toward: 1, after: 0.02, rise: 0.05, fall: 0.25)
        let quickDown = 1 - Loudness.smoothed(1, toward: 0, after: 0.02, rise: 0.05, fall: 0.25)
        #expect(quickUp > quickDown)
    }

    @Test func smoothingEdgeCases() {
        #expect(Loudness.smoothed(0.3, toward: 0.9, after: 0, rise: 0.05, fall: 0.25) == 0.3)
        #expect(Loudness.smoothed(0.3, toward: 0.9, after: 0.1, rise: 0, fall: 0.25) == 0.9)
        #expect(Loudness.smoothed(0.3, toward: 0.9, after: -1, rise: 0.05, fall: 0.25) == 0.3)
    }
}
