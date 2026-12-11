import Foundation

/// Find the snaps before the hum and fit a steady beat through them: `snaps.py`, ported.
///
/// A snap is a short, bright transient: almost all of its energy is above 2 kHz, where a hum
/// has very little. The snaps are a count-in, so only the ones before the hum starts count.
/// Snapping on through the hum is fine; those are ignored.
enum Snaps {
    static let snapFmin = 2000.0 // Hz. A snap is bright; a hum is not.
    static let slowestBeat = 1.5, fastestBeat = 0.25 // seconds per beat: 40 to 240 bpm
    static let maxJitter = 0.15 // snaps this uneven (rms error, in beats) are not a tempo
    static let frame = 512 // samples, about 23 ms: short enough to place a snap
    static let snapShare = 0.25 // of the loudest snap's brightness: weaker bursts are not snaps
    static let apart = 12 // frames, about 140 ms: two snaps can't be closer than this
    static let settle = 0.1 // seconds. The recording starting reads as an onset

    /// The beat the snaps set: beat 0 is the first snap.
    struct Grid: Equatable {
        let start: Double // seconds
        let period: Double // seconds per beat
        let jitter: Double // how far the snaps sat off the fitted line, rms, in beats

        var bpm: Double { 60 / period }
        func beat(_ seconds: Double) -> Double { (seconds - start) / period }
    }

    /// Times, in seconds, of the snaps that come before `before` (the hum's start).
    ///
    /// The loudest one sets the scale: anything much weaker (a finger brushing the phone, a
    /// breath, the room) is not one of the count-in, and keeping those is what stops a steady
    /// beat from fitting.
    static func find(in samples: [Float], before: Double) -> [Double] {
        guard samples.count >= frame * 2 else { return [] }
        let bright = DSP.spectralSum(samples, fromBin: Int(snapFmin * Double(frame) / DSP.sampleRate))
        let times = DSP.times(bright.count)
        let counted = times.map { $0 >= settle && $0 < before - 0.05 }
        guard let loudest = bright.indices.filter({ counted[$0] }).map({ bright[$0] }).max() else { return [] }
        let loudEnough = snapShare * loudest
        var found: [Double] = []
        for index in bright.indices where counted[index] && bright[index] >= loudEnough {
            let neighborhood = bright[max(0, index - apart)..<min(bright.count, index + apart + 1)]
            if bright[index] == neighborhood.max() { found.append(round3(times[index])) }
        }
        return found
    }

    /// A least-squares beat through the snaps, or nil if they don't make a steady one.
    ///
    /// A missed snap is fine: each snap is numbered by how many median gaps it sits from the
    /// first, so a skipped one leaves a hole instead of bending the line.
    static func fitGrid(_ snaps: [Double]) -> Grid? {
        guard snaps.count >= 2, let first = snaps.first else { return nil }
        let guess = DSP.median(zip(snaps.dropFirst(), snaps).map { $0 - $1 })
        guard fastestBeat <= guess, guess <= slowestBeat else { return nil }
        let counts = snaps.map { Double(pythonRound(($0 - first) / guess)) }
        guard Set(counts).count == counts.count else { return nil } // a flam or an echo
        // The least-squares line through (count, time).
        let meanCount = DSP.mean(counts), meanTime = DSP.mean(snaps)
        var spread = 0.0, covariance = 0.0
        for (count, time) in zip(counts, snaps) {
            spread += (count - meanCount) * (count - meanCount)
            covariance += (count - meanCount) * (time - meanTime)
        }
        let period = covariance / spread
        let start = meanTime - period * meanCount
        var squares: [Double] = []
        for (count, time) in zip(counts, snaps) {
            let residual = time - (start + period * count)
            squares.append(residual * residual)
        }
        let jitter = DSP.mean(squares).squareRoot() / period
        guard fastestBeat <= period, period <= slowestBeat, jitter <= maxJitter else { return nil }
        return Grid(start: start, period: period, jitter: jitter)
    }
}
