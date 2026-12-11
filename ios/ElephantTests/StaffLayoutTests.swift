import Testing
@testable import Elephant

/// Every note lands on the right line or space. If these break, every staff draws wrong.
struct StaffLayoutTests {
    // E4 is the treble bottom line, B4 the middle line, F5 the top line.
    @Test(arguments: [(64, 0), (65, 1), (71, 4), (77, 8), (60, -2), (81, 10)])
    func placesTrebleNotes(midi: Int, step: Int) {
        #expect(StaffPosition(midi: midi, clef: .treble).step == step)
    }

    // G2 is the bass bottom line, A3 the top line.
    @Test(arguments: [(43, 0), (57, 8), (40, -2)])
    func placesBassNotes(midi: Int, step: Int) {
        #expect(StaffPosition(midi: midi, clef: .bass).step == step)
    }

    @Test func writesBlackKeysAsSharps() {
        let cSharp = StaffPosition(midi: 61, clef: .treble)
        let cNatural = StaffPosition(midi: 60, clef: .treble)
        #expect(cSharp.isSharp)
        #expect(!cNatural.isSharp)
        #expect(cSharp.step == cNatural.step)
    }

    @Test(arguments: [(64, [Int]()), (60, [-2]), (57, [-2, -4]), (84, [10, 12])])
    func addsLedgerLines(midi: Int, ledgers: [Int]) {
        #expect(StaffPosition(midi: midi, clef: .treble).ledgerSteps == ledgers)
    }

    @Test func picksTheClefFromTheMiddleNote() {
        func note(_ midi: Int) -> Note {
            Note(midi: midi, onsetBeat: 0, durationBeats: 1, pitchConfidence: 1,
                 timingConfidence: 1, alternatives: [])
        }
        #expect(Clef.best(for: [note(48), note(50), note(52)]) == .bass)
        #expect(Clef.best(for: [note(67), note(69), note(72)]) == .treble)
        #expect(Clef.best(for: []) == .treble)
    }

    @Test func keepsTimingWhenNotesAreFarApart() {
        let notes = [0.0, 1, 2].map(note(onset:))
        #expect(StaffSpacing.positions(for: notes, beatWidth: 36, minGap: 22) == [0, 36, 72])
    }

    @Test func pushesCrowdedNotesApart() {
        // A short note at 0.75 then a note at beat 1: 9 points apart by timing, too close.
        let notes = [0.0, 0.75, 1, 2].map(note(onset:))
        #expect(StaffSpacing.positions(for: notes, beatWidth: 36, minGap: 22) == [0, 27, 49, 85])
    }

    @Test(arguments: [(4.0, true, false, 0, false), (3, true, true, 0, true), (2, true, true, 0, false),
                      (1.5, false, true, 0, true), (1, false, true, 0, false), (0.75, false, true, 1, true),
                      (0.5, false, true, 1, false), (0.25, false, true, 2, false)])
    func drawsEachLength(beats: Double, hollow: Bool, stem: Bool, flags: Int, dotted: Bool) {
        let shape = NoteShape(beats: beats)
        #expect(shape.isHollow == hollow)
        #expect(shape.hasStem == stem)
        #expect(shape.flags == flags)
        #expect(shape.isDotted == dotted)
    }

    @Test func roundsToTheClosestLength() {
        #expect(NoteShape(beats: 0.6) == NoteShape(beats: 0.5))
        #expect(NoteShape(beats: 1.1) == NoteShape(beats: 1))
        #expect(NoteShape(beats: 6) == NoteShape(beats: 4))
    }

    private func note(onset: Double) -> Note {
        Note(midi: 67, onsetBeat: onset, durationBeats: 1, pitchConfidence: 1,
             timingConfidence: 1, alternatives: [])
    }
}
