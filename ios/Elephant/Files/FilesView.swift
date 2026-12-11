import SwiftUI

/// Every capture, newest first. Each one is a file you can open, keep or trash. They are on
/// the phone, so the list is there with or without a network; pulling down backs up now.
struct FilesView: View {
    @Environment(Login.self) private var login: Login?
    @Environment(CaptureStore.self) private var store
    @State private var status = Capture.Status.inbox

    var body: some View {
        NavigationStack {
            List(store.captures(status: status)) { capture in
                NavigationLink {
                    CaptureDetailView(id: capture.id)
                } label: {
                    CaptureRow(capture: capture)
                }
            }
            .overlay {
                if store.captures(status: status).isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: "folder", description: emptyHint)
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("Show", selection: $status) {
                    Text("New").tag(Capture.Status.inbox)
                    Text("Kept").tag(Capture.Status.kept)
                    Text("Trash").tag(Capture.Status.trashed)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
            }
            .navigationTitle("Files")
            .toolbar {
                if Login.isConfigured, let login {
                    Button("Sign Out") { try? login.signOut() }
                }
            }
            .refreshable { await Backup(store: store).run() }
        }
    }

    private var emptyTitle: String {
        switch status {
        case .inbox: "No new files"
        case .kept: "Nothing kept yet"
        case .trashed: "Trash is empty"
        }
    }

    private var emptyHint: Text? {
        status == .inbox ? Text("Hum something on the Capture tab.") : nil
    }
}
