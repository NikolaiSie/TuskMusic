import Foundation

/// Track the hummed pitch and cut it into notes: `server/app/transcribe/pitch.py`, ported.
///
/// pYIN gives a fundamental and a voicing probability every frame. A note is a run of
/// sounding frames at one semitone. Runs break where the voice stops, where the level dips
/// and comes back (a repeated note, "mm-mm"), or where the pitch settles on a new
/// semitone. Short wobbles in between, like a slide from one note to the next, are folded
/// into the note they belong to.
struct PitchTrack {
    static let minNote = 0.07 // seconds; anything shorter is a glitch or a slide
    static let quietDB = -35.0 // below the loudest frame, a frame is silence
    static let floorDB = -50.0 // below full scale, a frame is silence however loud the rest is
    static let minVoicing = 0.02 // pYIN gives 0.01 to a frame with no pitch at all
    static let passing = 0.11 // seconds: shorter than this next to a real note is a scoop or a sag
    static let touching = 0.05 // seconds: two notes this close run into each other
    static let step = 0.6 // semitones: the voice has to move this far to begin another note
    static let settled = 0.5 // semitones: and hold within this much of its new pitch
    static let runnerUpShare = 0.1 // of a note's frames: less than this on another semitone is a blip
    static let dipDB = 6.0 // a dip this deep between two louder stretches is a new note
    static let dipReach = 8 // frames either side to look for the louder stretches, about 90 ms
    static let edgeFrame = 512 // a short window, about 23 ms, to find where a note starts and stops
    static let edgeDB = 15.0 // a note's edges are where it comes within this much of its loudest

    /// One note as heard, in seconds, before it is put on the beat.
    struct RawNote: Equatable {
        var start: Double
        var end: Double
        let midi: Int
        let pitch: Double // the fractional midi it was actually sung at
        let voicing: Double // mean pYIN voicing probability, 0...1
        let wobble: Double // standard deviation of the pitch, in semitones
        let runnersUp: [Int] // other semitones the voice spent time on, most first
    }

    let times: [Double]
    let midi: [Double] // fractional midi in the singer's own tuning, NaN where unvoiced
    let voicing: [Double]
    let levelDB: [Double]
    let edgeDB: [Double] // the level through the short window, for trimming edges
    let sounding: [Bool]

    init(samples: [Float]) {
        let pyin = PYIN.track(samples)
        let count = pyin.frequencies.count
        let rms = Array(DSP.rms(samples, frameLength: PYIN.frameLength).prefix(count))
        levelDB = DSP.amplitudeToDB(rms)
        // quietDB is measured against the loudest frame, so in a take with no hum in it the
        // room itself is the loudest thing and passes. This floor doesn't move with the take.
        let loud = DSP.amplitudeToDB(rms, ref: 1).map { $0 > Self.floorDB }
        edgeDB = DSP.amplitudeToDB(Array(DSP.rms(samples, frameLength: Self.edgeFrame).prefix(count)))
        var midi = [Double](repeating: .nan, count: count)
        let voicedFrames = pyin.voiced.indices.filter { pyin.voiced[$0] }
        if !voicedFrames.isEmpty {
            // Nobody hums at A = 440. Measure how far this singer sits from it and correct for
            // that, so a hum that is consistently a third of a semitone flat isn't read as half
            // of its notes off by one.
            let frequencies = voicedFrames.map { pyin.frequencies[$0] }
            let tuning = Self.tuning(frequencies)
            let tuned = frequencies.map { 12 * (log2($0) - log2(440)) + 69 - tuning }
            for (frame, value) in zip(voicedFrames, Self.median5(tuned)) { midi[frame] = value }
        }
        self.midi = midi
        times = DSP.times(count)
        voicing = pyin.voicedProbability.map { $0.isNaN ? 0 : $0 }
        let levels = levelDB
        sounding = (0..<count).map { pyin.voiced[$0] && loud[$0] && levels[$0] > Self.quietDB }
    }

    /// librosa.pitch_tuning(resolution: 0.01): the most common offset from A440, in semitones,
    /// from -0.5 up to 0.5.
    static func tuning(_ frequencies: [Double]) -> Double {
        let positive = frequencies.filter { $0 > 0 }
        guard !positive.isEmpty else { return 0 }
        let edges = (0...100).map { -0.5 + Double($0) * 0.01 }
        var counts = [Int](repeating: 0, count: 100)
        for frequency in positive {
            let octaves = 12 * log2(frequency / (440.0 / 16))
            var residual = octaves - (octaves / 1).rounded(.down)
            if residual >= 0.5 { residual -= 1 }
            var bin = min(99, max(0, Int((residual + 0.5) * 100)))
            if residual < edges[bin] { bin -= 1 }
            if bin < 99, residual >= edges[bin + 1] { bin += 1 }
            counts[max(0, bin)] += 1
        }
        var best = 0
        for bin in counts.indices where counts[bin] > counts[best] { best = bin }
        return edges[best]
    }

    /// A five-frame running median, the ends repeated: knocks out single-frame octave jumps.
    static func median5(_ values: [Double]) -> [Double] {
        guard let first = values.first, let last = values.last else { return values }
        let padded = [first, first] + values + [last, last]
        return values.indices.map { DSP.median(padded[$0..<($0 + 5)]) }
    }

    /// When the first note begins. Noise that pYIN called a pitch doesn't count, or a rustle
    /// before the count-in would hide the snaps that come after it.
    var humStart: Double? { notes().first?.start }

    /// The notes hummed from `after` on, with the slides between them folded in.
    func notes(after: Double = 0) -> [RawNote] {
        Self.foldPassing(stretches(after: after))
    }

    /// A voice scoops up into a note and sags off the end of one. Those moments have a pitch,
    /// but nobody sang them as notes: anything shorter than `passing` joins the note it runs
    /// into, or the one it trails off, and is dropped if it touches neither.
    static func foldPassing(_ found: [RawNote]) -> [RawNote] {
        var kept: [RawNote] = []
        var carried: Double? // where a scoop began, waiting for its note
        for (index, note) in found.enumerated() {
            let start = carried ?? note.start
            carried = nil
            if note.end - note.start >= passing {
                var whole = note
                whole.start = start
                kept.append(whole)
            } else if index + 1 < found.count, found[index + 1].start - note.end <= touching {
                carried = start
            } else if let previous = kept.last, note.start - previous.end <= touching {
                kept[kept.count - 1].end = note.end
            }
        }
        return kept
    }

    private func stretches(after: Double) -> [RawNote] {
        let minFrames = max(1, pythonRound(Self.minNote * DSP.sampleRate / Double(DSP.hop)))
        var found: [RawNote] = []
        let mask = sounding.indices.map { sounding[$0] && times[$0] >= after }
        for (start, end) in Self.runs(mask) {
            for (first, last) in Self.splitAtDips(levelDB, start: start, end: end) {
                for (low, high) in Self.splitAtNewPitches(midi, start: first, end: last, minFrames: minFrames) {
                    let (noteStart, noteEnd) = Self.trim(edgeDB, start: low, end: high)
                    if noteEnd - noteStart < minFrames { continue }
                    let sureness = DSP.mean(voicing[noteStart..<noteEnd])
                    if sureness < Self.minVoicing { continue } // noise: pYIN drew a pitch but found none
                    let pitch = DSP.median(midi[noteStart..<noteEnd])
                    found.append(RawNote(
                        start: times[noteStart],
                        end: times[noteEnd - 1] + Double(DSP.hop) / DSP.sampleRate,
                        midi: pythonRound(pitch),
                        pitch: pitch,
                        voicing: sureness,
                        wobble: DSP.standardDeviation(midi[noteStart..<noteEnd]),
                        runnersUp: Self.runnersUp(Array(midi[noteStart..<noteEnd]), Array(voicing[noteStart..<noteEnd]),
                                                  own: pythonRound(pitch))
                    ))
                }
            }
        }
        return found
    }

    /// The other semitones the frames of one note landed on, weighted by how sure pYIN was of
    /// each frame. A scoop up into the note or a sag at its end shows up here.
    static func runnersUp(_ midi: [Double], _ voicing: [Double], own: Int) -> [Int] {
        var weight: [Int: Double] = [:]
        var order: [Int] = [] // first appearance, which breaks ties as Python's sort does
        for (value, sure) in zip(midi, voicing) {
            let semitone = pythonRound(value)
            if weight[semitone] == nil { order.append(semitone) }
            weight[semitone, default: 0] += sure
        }
        let enough = runnerUpShare * weight.values.reduce(0, +)
        let others = order.enumerated().filter { $0.element != own && weight[$0.element, default: 0] >= enough }
        return others.sorted {
            let (left, right) = (weight[$0.element, default: 0], weight[$1.element, default: 0])
            return left != right ? left > right : $0.offset < $1.offset
        }.map(\.element)
    }

    /// pYIN's window is 93 ms wide, so it hears a note starting before it does and ending
    /// after. Pull both edges in to where the short-window level is near the peak.
    static func trim(_ levels: [Double], start: Int, end: Int) -> (Int, Int) {
        guard end > start, let peak = levels[start..<end].max() else { return (start, end) }
        let floor = peak - edgeDB
        var (start, end) = (start, end)
        while start < end, levels[start] < floor { start += 1 }
        while end > start, levels[end - 1] < floor { end -= 1 }
        return (start, end)
    }

    /// [start, end) of each stretch of true.
    static func runs(_ mask: [Bool]) -> [(Int, Int)] {
        var found: [(Int, Int)] = []
        var start: Int?
        for (index, isOn) in mask.enumerated() {
            if isOn, start == nil { start = index }
            if !isOn, let begun = start {
                found.append((begun, index))
                start = nil
            }
        }
        if let begun = start { found.append((begun, mask.count)) }
        return found
    }

    static func splitAtDips(_ level: [Double], start: Int, end: Int) -> [(Int, Int)] {
        var cuts: [Int] = []
        if end - dipReach > start + dipReach {
            for index in (start + dipReach)..<(end - dipReach) {
                let here = level[index]
                if here > level[index - 1] || here > level[index + 1] { continue }
                let before = level[(index - dipReach)..<index].max() ?? here
                let after = level[(index + 1)..<(index + 1 + dipReach)].max() ?? here
                let deep = before - here >= dipDB && after - here >= dipDB
                if deep, cuts.last.map({ index - $0 > dipReach }) ?? true { cuts.append(index) }
            }
        }
        let bounds = [start] + cuts + [end]
        return Array(zip(bounds.dropLast(), bounds.dropFirst()))
    }

    /// Cut one stretch of sound where the voice settles on a new pitch.
    ///
    /// Nobody holds a note dead on a semitone. A voice sitting between C and C sharp crosses
    /// the line between them over and over, and rounding each frame on its own would write
    /// that as a run of short notes. So a new note starts only when the pitch has moved more
    /// than `step` from where the current note has been sitting, and has settled there for as
    /// long as a note has to last. The slide on the way belongs to the note before.
    static func splitAtNewPitches(_ midi: [Double], start: Int, end: Int, minFrames: Int) -> [(Int, Int)] {
        let pitches = Array(midi[start..<end])
        var cuts = [0]
        if pitches.count >= minFrames {
            for index in minFrames...pitches.count {
                let recent = pitches[(index - minFrames)..<index]
                let center = DSP.median(recent)
                if recent.contains(where: { abs($0 - center) > settled }) { continue }
                let begun = index - minFrames
                guard let current = cuts.last, begun - current >= minFrames else { continue }
                if abs(center - DSP.median(pitches[current..<begun])) > step { cuts.append(begun) }
            }
        }
        let bounds = cuts + [pitches.count]
        // Two stretches that round to one semitone are one note: the voice drifted, not moved.
        struct Piece { let semitone: Int, start: Int, end: Int }
        var merged: [Piece] = []
        for (low, high) in zip(bounds.dropLast(), bounds.dropFirst()) {
            let semitone = pythonRound(DSP.median(pitches[low..<high]))
            if let last = merged.last, last.semitone == semitone {
                merged[merged.count - 1] = Piece(semitone: semitone, start: last.start, end: high)
            } else {
                merged.append(Piece(semitone: semitone, start: low, end: high))
            }
        }
        return merged.map { (start + $0.start, start + $0.end) }
    }
}
