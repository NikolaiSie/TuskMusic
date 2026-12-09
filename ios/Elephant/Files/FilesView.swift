import SwiftUI

/// Every capture, newest first. Each one is a file you can open, keep or trash.
struct FilesView: View {
    @Environment(Login.self) private var login: Login?
    @State private var captures: [Capture] = []
    @State private var status = Capture.Status.inbox
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(captures) { capture in
                NavigationLink {
                    CaptureDetailView(capture: capture) { await load() }
                } label: {
                    CaptureRow(capture: capture)
                }
            }
            .overlay {
                if let error {
                    ContentUnavailableView("Can't reach the server", systemImage: "wifi.slash",
                                           description: Text(error))
                } else if captures.isEmpty {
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
            .task(id: status) { await load() }
            .refreshable { await load() }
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

    private func load() async {
        do {
            captures = try await APIClient().files(status: status)
            error = nil
        } catch is CancellationError {
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}
