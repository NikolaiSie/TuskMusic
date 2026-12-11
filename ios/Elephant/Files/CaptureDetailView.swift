import SwiftUI

/// One capture: its notes, its name, and where it goes next. Changes are saved on the phone
/// at once and backed up later.
struct CaptureDetailView: View {
    let id: Capture.ID

    @Environment(CaptureStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isRenaming = false
    @State private var draftName = ""

    var body: some View {
        if let capture = store.capture(id: id) {
            details(capture)
        } else {
            ContentUnavailableView("Not on this phone", systemImage: "questionmark.folder")
        }
    }

    private func details(_ capture: Capture) -> some View {
        List {
            Section("Notes") {
                if capture.notes.isEmpty {
                    Text("No notes heard.")
                        .foregroundStyle(.secondary)
                } else {
                    ScoreView(capture: capture)
                }
            }
            Section {
                LabeledContent("Recorded", value: capture.createdAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Notes", value: capture.notes.count.formatted())
                if let tempo = capture.tempoBpm {
                    LabeledContent("Tempo", value: "\(tempo.formatted(.number.precision(.fractionLength(0)))) bpm")
                }
                if let key = capture.key {
                    LabeledContent("Key", value: key)
                }
            }
            Section {
                if capture.status != .kept {
                    Button("Keep") { move(to: .kept, event: .captureKept) }
                }
                if capture.status == .trashed {
                    Button("Put Back in New") { move(to: .inbox, event: nil) }
                } else {
                    Button("Move to Trash", role: .destructive) { move(to: .trashed, event: .captureTrashed) }
                }
            }
        }
        .navigationTitle(CaptureSummary.title(for: capture))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Rename") {
                draftName = capture.name ?? ""
                isRenaming = true
            }
        }
        .alert("Rename Capture", isPresented: $isRenaming) {
            TextField(CaptureSummary.name(for: capture.createdAt), text: $draftName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { rename(to: draftName) }
        } message: {
            Text("Leave it empty to go back to the date.")
        }
    }

    private func rename(to name: String) {
        store.rename(id, to: name)
    }

    private func move(to status: Capture.Status, event: AnalyticsEvent?) {
        store.move(id, to: status)
        if let event { Analytics.record(event) }
        dismiss()
    }
}
