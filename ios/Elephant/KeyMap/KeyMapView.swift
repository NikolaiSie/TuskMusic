import SwiftUI

/// Where the music lives: the circle of fifths, with the key of the chosen capture lit.
struct KeyMapView: View {
    @Environment(CaptureStore.self) private var store
    @State private var chosenID: Capture.ID?
    /// A key tapped on the circle, waiting for the person to confirm it.
    @State private var proposed: MusicalKey?

    /// New and kept captures, newest first. Trashed ones stay out of the way.
    private var captures: [Capture] { store.captures.filter { $0.status != .trashed } }

    /// The capture the circle shows: the one tapped, or the newest.
    private var chosen: Capture? { captures.first { $0.id == chosenID } ?? captures.first }
    private var key: MusicalKey? { chosen?.key.flatMap(MusicalKey.init) }

    var body: some View {
        NavigationStack {
            Group {
                if captures.isEmpty {
                    ContentUnavailableView("No key yet", systemImage: "circle.dashed",
                                           description: Text("Capture a melody and its key shows up here."))
                } else {
                    List {
                        Section {
                            circle
                        }
                        Section("Captures") {
                            ForEach(captures) { capture in
                                row(for: capture)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Key")
        }
    }

    private var circle: some View {
        VStack(spacing: 12) {
            CircleOfFifthsView(key: key) { picked in
                if picked != key { proposed = picked }
            }
            .frame(maxWidth: 340)
            if let key {
                Text(isCorrected ? key.name : key.likelyName)
                    .font(.title2.bold())
                Text("Relative \(key.relative.mode.rawValue): \(key.relative.name)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(isCorrected ? "Set by you." : "A best guess from the notes. Not right? Tap the key it should be.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Not enough notes to tell the key")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Tap the key it's in to set it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Menu("Change the key") {
                ForEach([MusicalKey.Mode.major, .minor], id: \.self) { mode in
                    Section(mode.rawValue.capitalized) {
                        ForEach(MusicalKey.ring(mode), id: \.self) { option in
                            Button(option.name) { proposed = option }
                        }
                    }
                }
            }
            .font(.footnote)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .confirmationDialog("Change the key to \(proposed?.name ?? "")?", isPresented: isProposing,
                            titleVisibility: .visible) {
            Button("Change to \(proposed?.name ?? "")") {
                if let proposed, let chosen { store.correctKey(chosen.id, to: proposed) }
            }
        }
    }

    /// A key the person set reads as fact, not "Likely". The phone remembers it across launches.
    private var isCorrected: Bool { chosen?.keyCorrected == true }

    private var isProposing: Binding<Bool> {
        Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } })
    }

    private func row(for capture: Capture) -> some View {
        Button {
            chosenID = capture.id
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(capture.createdAt, style: .relative)
                    Text(capture.key ?? "No key")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if capture.id == chosen?.id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    KeyMapView()
        .environment(CaptureStore(folder: CaptureStore.folder(for: "preview")))
}
