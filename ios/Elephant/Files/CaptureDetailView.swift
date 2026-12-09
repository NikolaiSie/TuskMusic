import SwiftUI

/// One capture: its notes, its name, and where it goes next.
struct CaptureDetailView: View {
    @State private var capture: Capture
    /// Tells the list that this capture has moved or been renamed.
    let onMove: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var isRenaming = false
    @State private var draftName = ""

    init(capture: Capture, onMove: @escaping () async -> Void) {
        _capture = State(initialValue: capture)
        self.onMove = onMove
    }

    var body: some View {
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
            } footer: {
                if let error { Text(error) }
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
        Task {
            do {
                capture = try await APIClient().rename(capture, to: name)
                await onMove()
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func move(to status: Capture.Status, event: AnalyticsEvent?) {
        Task {
            do {
                try await APIClient().move(capture, to: status)
                if let event { Analytics.record(event) }
                await onMove()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
