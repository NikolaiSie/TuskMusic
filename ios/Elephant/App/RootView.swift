import SwiftUI

/// The three tabs, sharing one person's captures. They live on the phone, so everything works
/// offline; whenever the app is open and something changes, they are backed up to the server.
struct RootView: View {
    @State private var store: CaptureStore
    @Environment(\.scenePhase) private var scenePhase

    init(owner: String) {
        _store = State(initialValue: CaptureStore(folder: CaptureStore.folder(for: owner)))
    }

    init(store: CaptureStore) {
        _store = State(initialValue: store)
    }

    var body: some View {
        TabView {
            Tab("Capture", systemImage: "waveform") {
                CaptureView()
            }
            Tab("Files", systemImage: "folder") {
                FilesView()
            }
            Tab("Key", systemImage: "circle.dashed") {
                KeyMapView()
            }
        }
        .environment(store)
        .onChange(of: store.revision) { backUp() }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active { backUp() }
        }
    }

    private func backUp() {
        Task { await Backup(store: store).run() }
    }
}

#Preview {
    RootView(owner: "preview")
}
