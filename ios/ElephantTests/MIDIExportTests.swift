import Foundation
import Testing
@testable import Elephant

/// The exported file is a valid Standard MIDI File with the right notes at the right times.
struct MIDIExportTests {
    @Test(arguments: [(0, [UInt8(0x00)]), (127, [0x7F]), (128, [0x81, 0x00]), (480, [0x83, 0x60]),
                      (0x0FFFFFFF, [0xFF, 0xFF, 0xFF, 0x7F])])
    func writesVariableLengthNumbers(value: Int, bytes: [UInt8]) {
        #expect(MIDIFile.variableLength(value) == bytes)
    }

    @Test func writesAOneNoteFileByteForByte() {
        let data = MIDIFile.data(for: [note(60, onset: 0, beats: 1)], tempoBpm: 120)
        let expected: [UInt8] = [
            0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0,  // MThd, format 0, 1 track, 480
            0x4D, 0x54, 0x72, 0x6B, 0, 0, 0, 28,                          // MTrk, 28 bytes
            0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,                     // tempo: 500,000 µs a beat
            0x00, 0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08,               // 4/4
            0x00, 0x90, 60, 100,                                          // C4 on
            0x83, 0x60, 0x80, 60, 64,                                     // one beat later, off
            0x00, 0xFF, 0x2F, 0x00                                        // end of track
        ]
        #expect([UInt8](data) == expected)
    }

    @Test func startsAtTheFirstNoteNotTheCountIn() {
        let events = MIDIFile.events(for: [note(67, onset: 4, beats: 0.5)])
        #expect(events.map(\.tick) == [0, 240])
    }

    @Test func repeatedNotesStayTwoNotes() {
        let events = MIDIFile.events(for: [note(67, onset: 0, beats: 1), note(67, onset: 1, beats: 1)])
        #expect(events.map(\.isOn) == [true, false, true, false])
        #expect(events.map(\.tick) == [0, 480, 480, 960])
    }

    @Test func usesTheDefaultTempoWithoutOne() {
        let withNone = MIDIFile.data(for: [note(60, onset: 0, beats: 1)], tempoBpm: nil)
        let at120 = MIDIFile.data(for: [note(60, onset: 0, beats: 1)], tempoBpm: 120)
        #expect(withNone == at120)
    }

    @Test func namesTheFileByWhenItWasHummed() {
        let capture = Capture(id: "c1", createdAt: Date(timeIntervalSince1970: 0), status: .kept,
                              tempoBpm: nil, beatOnsets: [], key: nil, notes: [])
        let name = MIDIExport(capture: capture).fileName
        #expect(name.hasPrefix("Tusk "))
        #expect(name.hasSuffix(".mid"))
    }

    private func note(_ midi: Int, onset: Double, beats: Double) -> Note {
        Note(midi: midi, onsetBeat: onset, durationBeats: beats, pitchConfidence: 1,
             timingConfidence: 1, alternatives: [])
    }
}
