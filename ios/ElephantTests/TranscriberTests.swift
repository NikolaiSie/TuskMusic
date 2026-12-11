import Foundation
import Testing
@testable import Elephant

/// The phone's transcriber, piece by piece. Where a number is asserted, it is the one the
/// server's Python gives for the same input, so the two stay in step.
struct TranscriberTests {
    /// Four clicks half a second apart (120 bpm), then C4, E4 and G4 on beats 4, 5 and 6:
    /// the same take the Python transcriber reads as 120.1 bpm and notes at 4.02, 5.02, 6.02.
    static func countInAndThreeNotes() -> [Float] {
        let rate = DSP.sampleRate
        var samples = [Float](repeating: 0, count: Int(rate * 4.5))
        for click in 0..<4 {
            let start = Int(rate * (0.5 + 0.5 * Double(click)))
            for offset in 0..<64 { samples[start + offset] = offset.isMultiple(of: 2) ? 0.5 : -0.5 }
        }
        for (index, midi) in [60, 64, 67].enumerated() {
            let frequency = 440 * pow(2, Double(midi - 69) / 12)
            let start = Int(rate * (2.5 + 0.5 * Double(index))), length = Int(rate * 0.45)
            for offset in 0..<length {
                let time = Double(offset) / rate
                let envelope = min(1, min(time, Double(length) / rate - time) / 0.02)
                let tone = 0.3 * sin(2 * .pi * frequency * time) + 0.1 * sin(4 * .pi * frequency * time)
                samples[start + offset] += Float(tone * envelope)
            }
        }
        return samples
    }

    @Test func findsTheTempoAndTheNotesOfAKnownTake() {
        let result = Transcriber.transcribe(samples: Self.countInAndThreeNotes())
        #expect(result.tempoBpm == 120.1)
        #expect(result.beatOnsets.count == 4)
        #expect(result.notes.map(\.midi) == [60, 64, 67])
        for (note, beat) in zip(result.notes, [4.0, 5.0, 6.0]) {
            #expect(abs(note.onsetBeat - beat) < 0.05)
            #expect(note.pitchConfidence > 0.9)
        }
        #expect(result.key == nil) // three notes are too few to say
    }

    @Test func silenceHasNoNotesAndNoTempo() {
        let result = Transcriber.transcribe(samples: [Float](repeating: 0, count: 22_050))
        #expect(result.notes.isEmpty)
        #expect(result.tempoBpm == nil)
        #expect(Transcriber.transcribe(samples: []).notes.isEmpty)
    }

    @Test func pyinHearsASteadyTone() {
        let samples = (0..<22_050).map { Float(0.3 * sin(2 * .pi * 220 * Double($0) / DSP.sampleRate)) }
        let output = PYIN.track(samples)
        let heard = output.frequencies.indices.filter { output.voiced[$0] }.map { output.frequencies[$0] }
        #expect(heard.count > output.frequencies.count / 2)
        #expect(abs(DSP.median(heard) - 220) < 2)
    }

    @Test func pyinUsesLibrosasBins() {
        #expect(PYIN.pitchBins == 482)
        #expect(PYIN.minPeriod == 21)
        #expect(PYIN.maxPeriod == 340)
        #expect(abs(PYIN.betaProbabilities().reduce(0, +) - 1) < 1e-9)
    }

    @Test func aMissedSnapLeavesAHole() throws {
        let grid = try #require(Snaps.fitGrid([0.5, 1.0, 2.0, 2.5]))
        #expect(abs(grid.bpm - 120) < 0.01)
        #expect(grid.jitter < 1e-9)
        #expect(abs(grid.beat(2.5) - 4) < 1e-9)
    }

    @Test func unevenOrDoubledSnapsAreNoTempo() {
        #expect(Snaps.fitGrid([0.5]) == nil)
        #expect(Snaps.fitGrid([0.5, 0.52, 1.0]) == nil) // a flam
        #expect(Snaps.fitGrid([0.5, 0.6, 0.7]) == nil) // faster than 240 bpm
        #expect(Snaps.fitGrid([0.5, 1.0, 1.8, 2.0]) == nil) // too uneven
    }

    private func notes(_ midis: [Int]) -> [Note] {
        midis.enumerated().map {
            Note(midi: $0.element, onsetBeat: Double($0.offset), durationBeats: 1,
                 pitchConfidence: 1, timingConfidence: 1, alternatives: [])
        }
    }

    @Test func aScaleSaysItsKey() {
        #expect(KeyDetection.detect(notes([60, 62, 64, 65, 67, 69, 71, 72])) == "C major")
        #expect(KeyDetection.detect(notes([57, 59, 60, 62, 64, 65, 67, 69, 69, 57])) == "A minor")
    }

    @Test func tooLittleSaysNoKey() {
        #expect(KeyDetection.detect(notes([60, 62, 64])) == nil)
        #expect(KeyDetection.detect(notes([60, 64, 67, 60, 64, 67])) == nil) // three pitch classes
    }

    @Test func tuningIsTheCommonestOffset() {
        let flat = (0..<20).map { _ in 440 * pow(2, -0.3 / 12) }
        #expect(abs(PitchTrack.tuning(flat) + 0.3) < 0.011)
        #expect(PitchTrack.tuning([]) == 0)
    }

    @Test func pythonRoundingGoesToEven() {
        #expect(pythonRound(2.5) == 2)
        #expect(pythonRound(3.5) == 4)
        #expect(pythonRound(-0.5) == 0)
    }

    @Test func runsAndMediansMatchNumpy() {
        #expect(PitchTrack.runs([false, true, true, false, true]).map { [$0.0, $0.1] } == [[1, 3], [4, 5]])
        #expect(PitchTrack.median5([1, 9, 1, 1, 1]) == [1, 1, 1, 1, 1])
        #expect(DSP.median([1, 2, 3, 4]) == 2.5)
    }

    @Test func aScoopJoinsTheNoteItRunsInto() {
        func raw(_ start: Double, _ end: Double, _ midi: Int) -> PitchTrack.RawNote {
            PitchTrack.RawNote(start: start, end: end, midi: midi, pitch: Double(midi), voicing: 1,
                               wobble: 0, runnersUp: [])
        }
        let folded = PitchTrack.foldPassing([raw(1.0, 1.05, 59), raw(1.06, 1.5, 60), raw(1.52, 1.6, 61)])
        #expect(folded == [raw(1.0, 1.6, 60)])
    }

    private func heard(_ midi: Int, sung: Double) -> PitchTrack.RawNote {
        PitchTrack.RawNote(start: 0, end: 1, midi: midi, pitch: sung, voicing: 0.9, wobble: 0.1, runnersUp: [])
    }

    @Test func anOutOfKeyNoteLeaningIntoTheKeyIsTheKeyNote() {
        let cMajor = KeyDetection.scale("C major")
        let moved = Transcriber.towardKey(heard(61, sung: 60.7), inKey: cMajor)
        #expect(moved.midi == 60)
        #expect(moved.runnersUp == [61])
        #expect(Transcriber.towardKey(heard(66, sung: 66.2), inKey: cMajor).midi == 67)
        #expect(Transcriber.towardKey(heard(62, sung: 62.4), inKey: cMajor).midi == 62) // in the key
        #expect(Transcriber.towardKey(heard(61, sung: 61.05), inKey: cMajor).midi == 61) // sung on pitch
    }

    @Test func scalesNameTheirPitchClasses() {
        #expect(KeyDetection.scale("A minor") == [9, 11, 0, 2, 4, 5, 7])
        #expect(KeyDetection.scale("F♯ minor") == [6, 8, 9, 11, 1, 2, 4])
        #expect(KeyDetection.scale("B♭ major") == [10, 0, 2, 3, 5, 7, 9])
    }
}
