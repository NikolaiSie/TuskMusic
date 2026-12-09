import Foundation
import Testing
@testable import Elephant

/// Each row in Files names the capture and sums it up in a few words.
struct CaptureRowTests {
    @Test func namesACaptureByWhenItWasHummed() {
        // 2026-11-19 20:04 in New York.
        let date = Date(timeIntervalSince1970: 1_795_136_640)
        let name = CaptureSummary.name(for: date, locale: Locale(identifier: "en_US"),
                                       timeZone: TimeZone(identifier: "America/New_York") ?? .gmt)
        #expect(name.hasPrefix("Capture · Nov 19"))
        #expect(name.contains("8:04"))
    }

    @Test func sumsUpNotesTempoAndKey() {
        #expect(CaptureSummary.details(for: capture(notes: 10, tempo: 81.4, key: "G major"))
                == "10 notes · 81 bpm · G major")
    }

    @Test func leavesOutWhatWasntFound() {
        #expect(CaptureSummary.details(for: capture(notes: 3, tempo: nil, key: nil)) == "3 notes")
    }

    @Test func saysOneNoteNotOneNotes() {
        #expect(CaptureSummary.details(for: capture(notes: 1, tempo: 90, key: nil)) == "1 note · 90 bpm")
    }

    @Test func saysWhenNothingWasHeard() {
        #expect(CaptureSummary.details(for: capture(notes: 0, tempo: 90, key: "C major")) == "No notes heard")
    }

    private func capture(notes count: Int, tempo: Double?, key: String?) -> Capture {
        let notes = (0..<count).map {
            Note(midi: 60, onsetBeat: Double($0), durationBeats: 1, pitchConfidence: 1,
                 timingConfidence: 1, alternatives: [])
        }
        return Capture(id: "c", createdAt: .now, status: .inbox, tempoBpm: tempo, beatOnsets: [],
                       key: key, notes: notes)
    }
}

/// Naming a capture: the row shows the name, and the request always says what the name is.
struct CaptureNameTests {
    @Test func showsTheNameWhenThereIsOne() {
        let named = Capture(id: "c", createdAt: .now, name: "Chorus idea", status: .inbox, tempoBpm: nil,
                            beatOnsets: [], key: nil, notes: [])
        #expect(CaptureSummary.title(for: named) == "Chorus idea")
    }

    @Test func showsTheDateUntilItIsNamed() {
        let unnamed = Capture(id: "c", createdAt: .now, status: .inbox, tempoBpm: nil, beatOnsets: [],
                              key: nil, notes: [])
        #expect(CaptureSummary.title(for: unnamed).hasPrefix("Capture · "))
    }

    @Test func sendsTheName() throws {
        #expect(String(bytes: try APIClient.renameBody("Verse"), encoding: .utf8) == #"{"name":"Verse"}"#)
    }

    @Test func clearingSendsNullRatherThanNothing() throws {
        #expect(String(bytes: try APIClient.renameBody(nil), encoding: .utf8) == #"{"name":null}"#)
    }

    @Test func decodesANameFromTheServer() throws {
        let json = try #require(String(bytes: WireFormatTests.capture, encoding: .utf8))
            .replacingOccurrences(of: #""status": "inbox""#, with: #""name": "Hook", "status": "inbox""#)
        let capture = try APIClient.decoder.decode(Capture.self, from: Data(json.utf8))
        #expect(capture.name == "Hook")
    }

    @Test func decodesACaptureFromBeforeNames() throws {
        #expect(try APIClient.decoder.decode(Capture.self, from: WireFormatTests.capture).name == nil)
    }
}
