import Foundation

/// One hummed idea. Mirrors `CaptureOut` in docs/openapi.json. The phone keeps its own copy
/// (`CaptureStore`) and the server backs it up.
struct Capture: Codable, Identifiable, Hashable {
    enum Status: String, Codable {
        case inbox, kept, trashed
    }

    let id: String
    let createdAt: Date
    /// What the person called it, or nil until they name it. Optional in the decoder too, so a
    /// server from before names still decodes.
    var name: String?
    var status: Status
    let tempoBpm: Double?
    let beatOnsets: [Double]
    var key: String?
    /// Whether the person set the key by hand, rather than the detector guessing it. Optional
    /// in the decoder too, so a server from before migration 0004 still decodes.
    var keyCorrected: Bool?
    let notes: [Note]
}

/// One note. Pitch and timing confidence are separate because they fail differently.
struct Note: Codable, Hashable {
    let midi: Int                // 62 = D4
    let onsetBeat: Double
    let durationBeats: Double
    let pitchConfidence: Double  // 0...1, how steady the fundamental was
    let timingConfidence: Double // 0...1, how close to the fitted grid
    let alternatives: [Int]      // shown when a faint note is tapped

    /// "D4", for the tap-a-note label.
    var name: String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[midi % 12])\(midi / 12 - 1)"
    }
}
