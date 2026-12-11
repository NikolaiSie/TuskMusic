import SwiftUI

/// What shows when a note is tapped: what the app heard, how sure it is, and what else the note
/// might have been.
struct NoteDetailsView: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(note.name)
                .font(.title2.bold())
            LabeledContent("Pitch", value: NoteDetails.sureness(note.pitchConfidence))
            LabeledContent("Timing", value: NoteDetails.sureness(note.timingConfidence))
            if note.alternatives.isEmpty {
                Text("No other guesses.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("It might also be")
                        .foregroundStyle(.secondary)
                    Text(note.alternatives.map(PitchName.of).joined(separator: " or "))
                        .font(.headline)
                }
            }
        }
        .padding()
        .frame(minWidth: 200)
    }
}

/// The words behind the details, kept apart from the view so they can be tested.
enum NoteDetails {
    /// A confidence as a person would say it, since a percentage reads as more precise than it is.
    static func sureness(_ confidence: Double) -> String {
        switch confidence {
        case 0.8...: return "Sure"
        case 0.5..<0.8: return "Fairly sure"
        default: return "Unsure"
        }
    }
}

extension AnalyticsEvent {
    /// The confidence is rounded to one decimal: a count-like number, never note content.
    static func noteTapped(confidence: Double) -> AnalyticsEvent {
        AnalyticsEvent(name: "note_tapped", properties: [
            "confidence": .number((confidence * 10).rounded() / 10)
        ])
    }
}

#Preview("Unsure, with alternatives") {
    NoteDetailsView(note: Note(midi: 69, onsetBeat: 1, durationBeats: 1, pitchConfidence: 0.35,
                               timingConfidence: 0.9, alternatives: [68, 70]))
}

#Preview("Sure, no alternatives") {
    NoteDetailsView(note: Note(midi: 67, onsetBeat: 0, durationBeats: 1, pitchConfidence: 0.95,
                               timingConfidence: 0.9, alternatives: []))
}
