import FirebaseAuth
import FirebaseCore
import Foundation
import GoogleSignIn
import Observation
import UIKit

/// Who is signed in, if anyone: the app works without an account, and signing in adds a backup
/// to the server. Firebase holds the password; our server only ever sees the ID token. Without a
/// GoogleService-Info.plist there is no login at all, so a clone of the repo still builds and runs
/// against a laptop server, which then backs everything up with no account.
@MainActor @Observable
final class Login {
    private(set) var isSignedIn = false
    /// The signed-in person's Firebase user ID: whose captures the phone shows and backs up.
    private(set) var userID: String?
    private var listener: AuthStateDidChangeListenerHandle?

    static let isConfigured = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil

    /// Whether captures go to the server: only for someone signed in, or with no login at all.
    var backsUp: Bool { Self.mayUseServer(isConfigured: Self.isConfigured, isSignedIn: isSignedIn) }

    nonisolated static func mayUseServer(isConfigured: Bool, isSignedIn: Bool) -> Bool {
        !isConfigured || isSignedIn
    }

    /// The same, from anywhere: nothing is sent to the server for someone not signed in.
    nonisolated static var mayUseServer: Bool {
        mayUseServer(isConfigured: FirebaseApp.app() != nil, isSignedIn: Auth.auth().currentUser != nil)
    }

    init() {
        guard Self.isConfigured else { return }
        FirebaseApp.configure()
        isSignedIn = Auth.auth().currentUser != nil
        userID = Auth.auth().currentUser?.uid
        listener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            MainActor.assumeIsolated {
                self?.isSignedIn = user != nil
                self?.userID = user?.uid
            }
        }
    }

    func signIn(email: String, password: String) async throws {
        _ = try await Auth.auth().signIn(withEmail: email, password: password)
    }

    func createAccount(email: String, password: String) async throws {
        _ = try await Auth.auth().createUser(withEmail: email, password: password)
    }

    /// Google's own sheet, then hand the result to Firebase. Cancelling it is not an error.
    func signInWithGoogle() async throws {
        guard let clientID = FirebaseApp.app()?.options.clientID,
              let presenter = Self.topViewController() else { return }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let result: GIDSignInResult
        do {
            result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        } catch GIDSignInError.canceled {
            return
        }
        guard let idToken = result.user.idToken?.tokenString else { return }
        let credential = GoogleAuthProvider.credential(withIDToken: idToken,
                                                       accessToken: result.user.accessToken.tokenString)
        _ = try await Auth.auth().signIn(with: credential)
    }

    func sendPasswordReset(email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }

    /// Delete the Firebase account. Firebase refuses unless the person signed in recently; that
    /// comes back as `AccountDeletion.SignInAgain`.
    func deleteUser() async throws {
        guard let user = Auth.auth().currentUser else { return }
        do {
            try await user.delete()
        } catch let error as NSError where error.code == AuthErrorCode.requiresRecentLogin.rawValue {
            throw AccountDeletion.SignInAgain()
        }
    }

    func signOut() throws {
        try Auth.auth().signOut()
        GIDSignIn.sharedInstance.signOut()
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive }
        var top = (scene as? UIWindowScene)?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// Firebase refreshes the token when it is close to expiring.
    nonisolated static func idToken() async throws -> String? {
        guard FirebaseApp.app() != nil, let user = Auth.auth().currentUser else { return nil }
        return try await user.getIDToken()
    }
}
