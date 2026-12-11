import SwiftUI

/// The three tabs, sharing one person's captures. They live on the phone, so everything works
/// offline and without an account; for someone signed in, whenever the app is open and something
/// changes, they are backed up to the server.
struct RootView: View {
    @State private var store: CaptureStore
    @Environment(Login.self) private var login: Login?
    @Environment(\.scenePhase) private var scenePhase
    private let owner: String

    init(owner: String) {
        self.owner = owner
        _store = State(initialValue: CaptureStore(folder: CaptureStore.folder(for: owner)))
    }

    init(store: CaptureStore) {
        owner = CaptureStore.noAccount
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
        .task {
            // Someone who used the app without an account and then signs in keeps what they made.
            if owner != CaptureStore.noAccount {
                store.adopt(CaptureStore(folder: CaptureStore.folder(for: CaptureStore.noAccount)))
            }
        }
        .onChange(of: store.revision) { backUp() }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active { backUp() }
        }
    }

    private func backUp() {
        guard login?.backsUp == true else { return }
        Task { await Backup(store: store).run() }
    }
}

#Preview {
    RootView(owner: "preview")
}
