import Foundation

/// Deleting an account, which App Review requires an app that makes accounts to offer
/// (Guideline 5.1.1(v)). In this order, so a failure never strands data no account can reach:
/// 1. the server deletes everything it holds for the person (safe to repeat),
/// 2. the phone deletes its copy,
/// 3. Firebase deletes the account itself, which signs the person out.
/// If Firebase wants a fresh sign-in first, the person is signed out and asked to sign in and
/// delete again; by then the first two steps are already done.
@MainActor
enum AccountDeletion {
    enum Outcome: Equatable {
        case deleted
        case signInAgain
    }

    /// Thrown by `deleteUser` when Firebase wants the person to have signed in recently.
    struct SignInAgain: Error {}

    static func run(store: CaptureStore, client: APIClient = APIClient(),
                    deleteUser: () async throws -> Void, signOut: () throws -> Void) async throws -> Outcome {
        try await client.deleteAccount()
        store.deleteEverything()
        do {
            try await deleteUser()
        } catch is SignInAgain {
            try? signOut()
            return .signInAgain
        }
        try? signOut()
        return .deleted
    }
}
