import Testing
@testable import Elephant

/// Tapping a note finds the right one and describes it in plain words.
struct NoteTapTests {
    private let positions: [Double] = [0, 36, 72]

    @Test(arguments: [(0.0, 0), (5, 0), (40, 1), (60, 2), (72, 2)])
    func findsTheClosestNote(offset: Double, index: Int) {
        #expect(StaffHitTest.note(atX: offset, positions: positions, tolerance: 13) == index)
    }

    @Test(arguments: [-20.0, 20, 100])
    func ignoresTapsBetweenOrPastNotes(offset: Double) {
        #expect(StaffHitTest.note(atX: offset, positions: positions, tolerance: 13) == nil)
    }

    @Test func findsNothingOnAnEmptyStaff() {
        #expect(StaffHitTest.note(atX: 0, positions: [], tolerance: 13) == nil)
    }

    @Test(arguments: [(69, "A4"), (68, "G♯4"), (60, "C4"), (48, "C3"), (73, "C♯5")])
    func namesPitches(midi: Int, name: String) {
        #expect(PitchName.of(midi) == name)
    }

    @Test func namesPitchesTheSameWayAsNotes() {
        for midi in 36...84 {
            let note = Note(midi: midi, onsetBeat: 0, durationBeats: 1, pitchConfidence: 1,
                            timingConfidence: 1, alternatives: [])
            #expect(PitchName.of(midi) == note.name)
        }
    }

    @Test(arguments: [(0.95, "Sure"), (0.8, "Sure"), (0.6, "Fairly sure"), (0.5, "Fairly sure"),
                      (0.35, "Unsure"), (0, "Unsure")])
    func describesConfidence(confidence: Double, words: String) {
        #expect(NoteDetails.sureness(confidence) == words)
    }

    @Test func roundsTheTappedConfidence() {
        #expect(AnalyticsEvent.noteTapped(confidence: 0.347).properties["confidence"] == .number(0.3))
    }
}
