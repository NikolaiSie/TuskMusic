import Foundation

/// Notes in, key out: `key.py`, ported.
///
/// The Krumhansl-Kessler method: count how long each pitch class sounds, then find the key
/// whose profile (how much each scale degree is heard in music in that key) correlates best
/// with the count. A short line, or one that sounds every pitch alike, gives no key: too many
/// keys fit it equally. Anything longer gets the best fit, however weak.
enum KeyDetection {
    // How strongly each scale degree, from the tonic up, belongs to a major or minor key
    // (Krumhansl and Kessler, 1982).
    static let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
    // Spelled as on the Key tab's circle of fifths.
    static let majorNames = ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    static let minorNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "G♯", "A", "B♭", "B"]
    // The scale degrees of each mode, in semitones from the tonic: major, and natural minor.
    static let majorScale = [0, 2, 4, 5, 7, 9, 11]
    static let minorScale = [0, 2, 3, 5, 7, 8, 10]
    static let minNotes = 6 // fewer than this is a fragment, not a line
    static let minPitchClasses = 4 // with three, too many keys fit equally well

    /// The key the notes are most likely in, like "D minor", or nil if they don't say.
    static func detect(_ notes: [Note]) -> String? {
        guard notes.count >= minNotes else { return nil }
        var heard = [Double](repeating: 0, count: 12)
        for note in notes { heard[((note.midi % 12) + 12) % 12] += max(note.durationBeats, 0) }
        guard heard.filter({ $0 != 0 }).count >= minPitchClasses,
              DSP.standardDeviation(heard) != 0 else { return nil }
        var best: (fit: Double, name: String)?
        for tonic in 0..<12 {
            for (profile, names, mode) in [(major, majorNames, "major"), (minor, minorNames, "minor")] {
                let rolled = (0..<12).map { profile[($0 - tonic + 12) % 12] }
                let fit = correlation(heard, rolled)
                if best.map({ fit > $0.fit }) ?? true { best = (fit, "\(names[tonic]) \(mode)") }
            }
        }
        return best?.name
    }

    /// The pitch classes (0 = C) of a key as `detect` names it, like "D minor".
    static func scale(_ key: String) -> Set<Int> {
        let parts = key.split(separator: " ").map(String.init)
        guard parts.count == 2 else { return [] }
        let (names, steps) = parts[1] == "major" ? (majorNames, majorScale) : (minorNames, minorScale)
        guard let tonic = names.firstIndex(of: parts[0]) else { return [] }
        return Set(steps.map { (tonic + $0) % 12 })
    }

    /// Pearson's correlation, as numpy.corrcoef gives it.
    static func correlation(_ left: [Double], _ right: [Double]) -> Double {
        let (meanLeft, meanRight) = (DSP.mean(left), DSP.mean(right))
        var product = 0.0, sumLeft = 0.0, sumRight = 0.0
        for (one, other) in zip(left, right) {
            product += (one - meanLeft) * (other - meanRight)
            sumLeft += (one - meanLeft) * (one - meanLeft)
            sumRight += (other - meanRight) * (other - meanRight)
        }
        return product / (sumLeft * sumRight).squareRoot()
    }
}
