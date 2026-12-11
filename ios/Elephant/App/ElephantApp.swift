import GoogleSignIn
import SwiftUI

/// The app's entry point: Capture, Files and Key, one tab each. No account is needed: signing in
/// (Files → Account) only adds a backup to the server.
@main
struct ElephantApp: App {
    @State private var login = Login()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            // Each account has its own captures, and so does using the app without one: signing in
            // or out swaps in that owner's store.
            RootView(owner: login.userID ?? CaptureStore.noAccount)
                .id(login.userID)
                .environment(login)
                .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
                .onChange(of: scenePhase, initial: true) {
                    if scenePhase == .active { Analytics.record(.appOpened) }
                }
        }
    }
}
