import SwiftUI

/// Every capture, newest first. Each one is a file you can open, keep or trash. They are on
/// the phone, so the list is there with or without a network; pulling down backs up now.
struct FilesView: View {
    @Environment(Login.self) private var login: Login?
    @Environment(CaptureStore.self) private var store
    @State private var status = Capture.Status.inbox
    @State private var isConfirmingDeletion = false
    @State private var isDeleting = false
    @State private var deletionMessage: String?
    @State private var isSigningIn = false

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
                    Menu("Account") {
                        if login.isSignedIn {
                            Button("Sign Out") { try? login.signOut() }
                        } else {
                            Button("Sign In to Back Up…") { isSigningIn = true }
                        }
                        Link("Privacy Policy", destination: APIConfig.privacyPolicy)
                        Link("Support", destination: APIConfig.support)
                        if login.isSignedIn {
                            Button("Delete Account…", role: .destructive) { isConfirmingDeletion = true }
                        }
                    }
                    .disabled(isDeleting)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if Login.isConfigured, login?.isSignedIn == false, !store.captures.isEmpty {
                    Button("Sign in to back up your captures", systemImage: "icloud.and.arrow.up") {
                        isSigningIn = true
                    }
                    .font(.footnote)
                    .padding(.bottom, 8)
                }
            }
            .sheet(isPresented: $isSigningIn) {
                if let login { SignInView(login: login) }
            }
            .refreshable {
                if login?.backsUp == true { await Backup(store: store).run() }
            }
            .confirmationDialog("Delete your account?", isPresented: $isConfirmingDeletion,
                                titleVisibility: .visible) {
                Button("Delete Account and Recordings", role: .destructive) {
                    Task { await deleteAccount() }
                }
            } message: {
                Text("This deletes your account and every recording and note, on this phone and on our server. "
                     + "It can't be undone.")
            }
            .alert("Account", isPresented: isShowingDeletionMessage) {
                Button("OK") { deletionMessage = nil }
            } message: {
                Text(deletionMessage ?? "")
            }
        }
    }

    private var isShowingDeletionMessage: Binding<Bool> {
        Binding(get: { deletionMessage != nil }, set: { if !$0 { deletionMessage = nil } })
    }

    private func deleteAccount() async {
        guard let login else { return }
        isDeleting = true
        defer { isDeleting = false }
        do {
            let outcome = try await AccountDeletion.run(store: store, deleteUser: login.deleteUser,
                                                        signOut: login.signOut)
            if outcome == .signInAgain {
                deletionMessage = "Your recordings are deleted. To finish deleting your account, sign in again "
                    + "and choose Delete Account once more."
            }
        } catch {
            deletionMessage = "Your account wasn't deleted: \(error.localizedDescription) "
                + "Check your connection and try again."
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
