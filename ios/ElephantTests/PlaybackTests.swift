import Testing
@testable import Elephant

/// Playback plays the notes at the capture's tempo, in order, each one heard on its own.
struct PlaybackTests {
    @Test(arguments: [(Double?.some(60), 1.0), (120, 0.5), (90, 2.0 / 3), (nil, 0.5), (0, 0.5), (-10, 0.5)])
    func turnsTempoIntoSecondsPerBeat(tempo: Double?, seconds: Double) {
        #expect(abs(NoteTiming(tempoBpm: tempo).secondsPerBeat - seconds) < 1e-9)
    }

    @Test func startsAtTheFirstNoteNotTheCountIn() {
        let events = NoteTiming(tempoBpm: 60).events(for: [note(67, onset: 4, beats: 1)])
        #expect(events.map(\.seconds) == [0, 0.9])
        #expect(events.map(\.kind) == [.noteOn, .noteOff])
    }

    @Test func playsAtTheCapturesTempo() {
        let notes = [note(67, onset: 0, beats: 1), note(69, onset: 1, beats: 2)]
        let ons = NoteTiming(tempoBpm: 120).events(for: notes).filter { $0.kind == .noteOn }
        #expect(ons.map(\.seconds) == [0, 0.5])
        #expect(ons.map(\.midi) == [67, 69])
        #expect(ons.map(\.index) == [0, 1])
    }

    @Test func repeatedNotesAreHeardAsTwo() {
        // Two G4s back to back: the first must stop before the second starts.
        let events = NoteTiming(tempoBpm: 60).events(for: [note(67, onset: 0, beats: 1), note(67, onset: 1, beats: 1)])
        #expect(events.map(\.kind) == [.noteOn, .noteOff, .noteOn, .noteOff])
        #expect(events[1].seconds < events[2].seconds)
    }

    @Test func skipsNotesWithNoLength() {
        let events = NoteTiming(tempoBpm: 60).events(for: [note(67, onset: 0, beats: 0), note(69, onset: 1, beats: 1)])
        #expect(events.map(\.midi) == [69, 69])
        #expect(events.map(\.index) == [1, 1])
    }

    @Test func noNotesPlayNothing() {
        #expect(NoteTiming(tempoBpm: 120).events(for: []).isEmpty)
    }

    private func note(_ midi: Int, onset: Double, beats: Double) -> Note {
        Note(midi: midi, onsetBeat: onset, durationBeats: beats, pitchConfidence: 1,
             timingConfidence: 1, alternatives: [])
    }
}
