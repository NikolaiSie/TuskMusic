import SwiftUI

/// One capture in the Files list, the way Voice Memos lists recordings: a name, then a short
/// summary. The staff waits until the capture is opened.
struct CaptureRow: View {
    let capture: Capture

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(CaptureSummary.title(for: capture))
                .font(.headline)
            Text(CaptureSummary.details(for: capture))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// The words in a row, kept apart from the view so they can be tested.
enum CaptureSummary {
    /// The name the person gave it, or the automatic one until they do.
    static func title(for capture: Capture) -> String {
        capture.name ?? name(for: capture.createdAt)
    }

    /// "Capture · Nov 19, 8:04 PM": the time it was hummed stands in for a name.
    static func name(for createdAt: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(locale: locale, timeZone: timeZone)
            .month(.abbreviated).day().hour().minute()
        style.calendar = Calendar(identifier: .gregorian)
        return "Capture · " + createdAt.formatted(style)
    }

    /// "10 notes · 81 bpm · G major", leaving out what the transcriber didn't find.
    static func details(for capture: Capture) -> String {
        guard !capture.notes.isEmpty else { return "No notes heard" }
        var parts = [capture.notes.count == 1 ? "1 note" : "\(capture.notes.count) notes"]
        if let tempo = capture.tempoBpm {
            parts.append("\(Int(tempo.rounded())) bpm")
        }
        if let key = capture.key {
            parts.append(key)
        }
        return parts.joined(separator: " · ")
    }
}
