import Foundation

/// Which clef the staff uses. A hum usually sits in one register, so the staff picks the clef
/// that keeps most notes on the five lines instead of on ledger lines.
enum Clef {
    case treble, bass

    /// The diatonic step of the bottom line: E4 for treble, G2 for bass.
    /// A diatonic step counts letters (C, D, E, ...) across octaves, so C4 is 28 and D4 is 29.
    var bottomLineStep: Int {
        switch self {
        case .treble: return 30
        case .bass: return 18
        }
    }

    var symbol: String {
        switch self {
        case .treble: return "𝄞"
        case .bass: return "𝄢"
        }
    }

    /// Treble when the middle note of the melody is middle C or higher, bass when it is lower.
    static func best(for notes: [Note]) -> Clef {
        let pitches = notes.map(\.midi).sorted()
        guard !pitches.isEmpty else { return .treble }
        return pitches[pitches.count / 2] >= 60 ? .treble : .bass
    }
}

/// Where one note sits on the staff. Pure math, no drawing, so it can be tested.
struct StaffPosition: Equatable {
    /// Half line-spaces above the bottom line: 0 is the bottom line, 1 the space above it,
    /// 8 the top line. Negative numbers are below the staff.
    let step: Int
    /// Black keys are written as sharps: C♯ sits on C's line with a ♯ in front.
    let isSharp: Bool

    init(midi: Int, clef: Clef) {
        // For each of the 12 semitones: its letter (C = 0 ... B = 6), spelled with sharps.
        let letters = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
        let sharps: Set<Int> = [1, 3, 6, 8, 10]
        let pitchClass = midi % 12
        let octave = midi / 12 - 1
        step = octave * 7 + letters[pitchClass] - clef.bottomLineStep
        isSharp = sharps.contains(pitchClass)
    }

    /// The short extra lines a note needs when it sits above or below the five lines.
    var ledgerSteps: [Int] {
        if step <= -2 { return Array(stride(from: -2, through: step, by: -2)) }
        if step >= 10 { return Array(stride(from: 10, through: step, by: 2)) }
        return []
    }
}

/// Where each note sits from left to right. Timing sets the spacing, but two notes never sit
/// closer than `minGap`, so a very short note doesn't end up under the next one.
enum StaffSpacing {
    /// One position per note, in the same order. Assumes the notes are in time order.
    static func positions(for notes: [Note], beatWidth: Double, minGap: Double) -> [Double] {
        var positions: [Double] = []
        // How far everything after a crowded spot has been pushed right, so later notes keep
        // their timing relative to each other.
        var shift = 0.0
        for note in notes {
            var position = note.onsetBeat * beatWidth + shift
            if let previous = positions.last, position < previous + minGap {
                shift += previous + minGap - position
                position = previous + minGap
            }
            positions.append(position)
        }
        return positions
    }
}

/// How a note of a given length is drawn: hollow or filled, with or without a stem,
/// how many flags, and whether it has a dot.
struct NoteShape: Equatable {
    let isHollow: Bool
    let hasStem: Bool
    let flags: Int
    let isDotted: Bool

    /// The lengths we can draw, in beats, and how each one looks. A dot adds half the length:
    /// a dotted half note is 2 + 1 = 3 beats.
    private static let table: [(beats: Double, shape: NoteShape)] = [
        (4, NoteShape(isHollow: true, hasStem: false, flags: 0, isDotted: false)),    // whole
        (3, NoteShape(isHollow: true, hasStem: true, flags: 0, isDotted: true)),      // dotted half
        (2, NoteShape(isHollow: true, hasStem: true, flags: 0, isDotted: false)),     // half
        (1.5, NoteShape(isHollow: false, hasStem: true, flags: 0, isDotted: true)),   // dotted quarter
        (1, NoteShape(isHollow: false, hasStem: true, flags: 0, isDotted: false)),    // quarter
        (0.75, NoteShape(isHollow: false, hasStem: true, flags: 1, isDotted: true)),  // dotted eighth
        (0.5, NoteShape(isHollow: false, hasStem: true, flags: 1, isDotted: false)),  // eighth
        (0.25, NoteShape(isHollow: false, hasStem: true, flags: 2, isDotted: false))  // sixteenth
    ]

    /// A plain filled head, for a capture with no beat: its lengths are in seconds, not beats,
    /// so a stem or a flag would claim a rhythm nobody snapped.
    static let pitchOnly = NoteShape(isHollow: false, hasStem: false, flags: 0, isDotted: false)

    /// The shape for the drawable length closest to `beats`. Longer than four beats draws as a
    /// whole note for now.
    init(beats: Double) {
        let closest = Self.table.min { abs($0.beats - beats) < abs($1.beats - beats) }
        self = closest?.shape ?? Self.table[4].shape
    }

    private init(isHollow: Bool, hasStem: Bool, flags: Int, isDotted: Bool) {
        self.isHollow = isHollow
        self.hasStem = hasStem
        self.flags = flags
        self.isDotted = isDotted
    }
}

/// How strongly a note is drawn. Pitch and timing fail differently, but a note the app is unsure
/// of either way is worth a second look, so the weaker of the two sets how faint it is.
enum NoteShading {
    /// The faintest a note gets, so even an unsure note can still be seen and tapped.
    static let faintest = 0.3

    /// 0.3 for a note the app has no idea about, 1 for one it is sure of. Without a beat every
    /// note's timing confidence is 0, which says nothing about the note, so only pitch counts.
    static func opacity(for note: Note, hasTempo: Bool) -> Double {
        let sureness = hasTempo ? min(note.pitchConfidence, note.timingConfidence) : note.pitchConfidence
        return faintest + (1 - faintest) * sureness
    }
}

/// Which note a tap lands on. Notes are found by how far across the staff the tap is, not how
/// high, so a tap anywhere above or below a note still finds it.
enum StaffHitTest {
    /// The index of the note closest to `offset`, or nil when no note is within `tolerance`.
    /// `offset` is measured the same way as `positions`: from the first note's slot.
    static func note(atX offset: Double, positions: [Double], tolerance: Double) -> Int? {
        let closest = positions.indices.min { abs(positions[$0] - offset) < abs(positions[$1] - offset) }
        guard let closest, abs(positions[closest] - offset) <= tolerance else { return nil }
        return closest
    }
}

/// A pitch's name, spelled the way the staff writes it: "A4", "C♯5".
enum PitchName {
    static func of(_ midi: Int) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[midi % 12])\(midi / 12 - 1)"
    }
}
