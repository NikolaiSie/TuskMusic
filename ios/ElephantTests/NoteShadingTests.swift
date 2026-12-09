import Testing
@testable import Elephant

/// A note is as faint as the app is unsure of it, by pitch or by timing, and a capture with no
/// beat is drawn as pitches only.
struct NoteShadingTests {
    @Test func aSureNoteIsDrawnFully() {
        #expect(NoteShading.opacity(for: note(pitch: 1, timing: 1), hasTempo: true) == 1)
    }

    @Test func aNoteNobodyIsSureOfIsFaintestButStillThere() {
        #expect(NoteShading.opacity(for: note(pitch: 0, timing: 0), hasTempo: true) == NoteShading.faintest)
    }

    // The weaker of the two sets the shade, whichever one it is.
    @Test(arguments: [(0.4, 0.9), (0.9, 0.4)])
    func eitherDoubtMakesANoteFaint(pitch: Double, timing: Double) {
        let both = NoteShading.opacity(for: note(pitch: pitch, timing: timing), hasTempo: true)
        let sureTiming = NoteShading.opacity(for: note(pitch: 0.4, timing: 1), hasTempo: true)
        #expect(both == sureTiming)
    }

    @Test func withoutABeatOnlyThePitchCounts() {
        // With no snaps the server sends a timing confidence of 0 for every note.
        let unbeaten = note(pitch: 0.9, timing: 0)
        #expect(NoteShading.opacity(for: unbeaten, hasTempo: false) == NoteShading.opacity(
            for: note(pitch: 0.9, timing: 1), hasTempo: true))
        #expect(NoteShading.opacity(for: unbeaten, hasTempo: false) > NoteShading.faintest)
    }

    @Test func pitchesOnlyHaveNoRhythm() {
        let shape = NoteShape.pitchOnly
        #expect(!shape.isHollow)
        #expect(!shape.hasStem)
        #expect(shape.flags == 0)
        #expect(!shape.isDotted)
    }

    private func note(pitch: Double, timing: Double) -> Note {
        Note(midi: 67, onsetBeat: 0, durationBeats: 1, pitchConfidence: pitch,
             timingConfidence: timing, alternatives: [])
    }
}
