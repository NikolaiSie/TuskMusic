import GoogleSignIn
import SwiftUI

/// The app's entry point: Capture, Files and Key, one tab each.
@main
struct ElephantApp: App {
    @State private var login = Login()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if login.needsSignIn {
                    SignInView(login: login)
                } else {
                    // A new person signing in gets their own captures: a new store, from scratch.
                    RootView(owner: login.userID ?? "local")
                        .id(login.userID)
                        .environment(login)
                }
            }
            .onOpenURL { GIDSignIn.sharedInstance.handle($0) }
            .onChange(of: scenePhase, initial: true) {
                if scenePhase == .active && !login.needsSignIn { Analytics.record(.appOpened) }
            }
        }
    }
}
