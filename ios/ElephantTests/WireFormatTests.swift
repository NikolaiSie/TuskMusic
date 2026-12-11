import Foundation
import Testing
@testable import Elephant

/// The app decodes exactly what the server sends. The fixture is a real response shape
/// from docs/openapi.json; if the server's schema changes, this is where the app finds out.
struct WireFormatTests {
    static let capture = Data("""
    {
      "id": "7d1c0e4a-0000-4000-8000-000000000001",
      "createdAt": "2026-10-27T15:40:00.123456Z",
      "status": "inbox",
      "tempoBpm": 92.0,
      "beatOnsets": [0.0, 0.652],
      "key": null,
      "notes": [
        {"midi": 62, "onsetBeat": 0, "durationBeats": 1, "pitchConfidence": 0.9,
         "timingConfidence": 0.8, "alternatives": [63]}
      ]
    }
    """.utf8)

    @Test func decodesACapture() throws {
        let capture = try APIClient.decoder.decode(Capture.self, from: Self.capture)
        #expect(capture.status == .inbox)
        #expect(capture.notes.first?.alternatives == [63])
        #expect(capture.keyCorrected == nil)
    }

    @Test func decodesAKeyThePersonSet() throws {
        let json = Data("""
        {"id": "7d1c0e4a-0000-4000-8000-000000000002", "createdAt": "2026-10-27T15:40:00Z",
         "status": "inbox", "tempoBpm": null, "beatOnsets": [], "key": "D minor",
         "keyCorrected": true, "notes": []}
        """.utf8)
        let capture = try APIClient.decoder.decode(Capture.self, from: json)
        #expect(capture.key == "D minor")
        #expect(capture.keyCorrected == true)
    }

    @Test(arguments: [(60, "C4"), (62, "D4"), (61, "C♯4"), (21, "A0")])
    func namesNotes(midi: Int, name: String) {
        let note = Note(midi: midi, onsetBeat: 0, durationBeats: 1, pitchConfidence: 1,
                        timingConfidence: 1, alternatives: [])
        #expect(note.name == name)
    }
}
