import SwiftUI

/// A capture's notes, and what you can do with them: tap a note to see what else it might be,
/// play the notes back, and export them as a MIDI file.
struct ScoreView: View {
    let capture: Capture

    @State private var player = NotePlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                StaffView(notes: capture.notes, tappable: true, highlighted: player.current,
                          hasTempo: capture.tempoBpm != nil)
            }
            if capture.tempoBpm == nil {
                Text("No beat was heard, so the staff shows pitches only.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    if player.isPlaying {
                        player.stop()
                    } else {
                        player.play(capture.notes, tempoBpm: capture.tempoBpm)
                    }
                } label: {
                    Label(player.isPlaying ? "Stop" : "Play",
                          systemImage: player.isPlaying ? "stop.fill" : "play.fill")
                }
                let export = MIDIExport(capture: capture)
                ShareLink(item: export, preview: SharePreview(export.fileName)) {
                    Label("Export MIDI", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(.bordered)
        }
        .onDisappear { player.stop() }
    }
}
