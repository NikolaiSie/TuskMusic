import Foundation
import Testing
@testable import Elephant

/// Deleting an account. An extension of BackupTests so it shares that suite's one-at-a-time
/// use of RouteStub.
extension BackupTests {
    @Test func deletionGoesServerThenPhoneThenAccount() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let capture = try await CaptureStoreTests.add(to: store)
        RouteStub.routes["DELETE /api/me"] = (204, Data())
        var steps: [String] = []
        let outcome = try await AccountDeletion.run(
            store: store, client: stubClient(),
            deleteUser: { steps.append(store.captures.isEmpty ? "account, phone already empty" : "account") },
            signOut: { steps.append("signed out") })
        #expect(outcome == .deleted)
        #expect(requests("DELETE").map { $0.url?.path } == ["/api/me"])
        #expect(steps == ["account, phone already empty", "signed out"])
        #expect(store.audio(for: capture.id) == nil)
        #expect(CaptureStore(folder: store.folder).captures.isEmpty) // gone after a relaunch too
    }

    @Test func ifTheServerFailsNothingIsDeleted() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        let capture = try await CaptureStoreTests.add(to: store)
        RouteStub.offline = true
        var accountDeleted = false
        await #expect(throws: URLError.self) {
            _ = try await AccountDeletion.run(store: store, client: stubClient(),
                                              deleteUser: { accountDeleted = true }, signOut: {})
        }
        #expect(!accountDeleted)
        #expect(store.capture(id: capture.id) != nil)
    }

    @Test func aStaleSignInEndsSignedOutWithTheDataAlreadyGone() async throws {
        let store = CaptureStore(folder: CaptureStoreTests.folder())
        _ = try await CaptureStoreTests.add(to: store)
        RouteStub.routes["DELETE /api/me"] = (204, Data())
        var signedOut = false
        let outcome = try await AccountDeletion.run(
            store: store, client: stubClient(),
            deleteUser: { throw AccountDeletion.SignInAgain() }, signOut: { signedOut = true })
        #expect(outcome == .signInAgain)
        #expect(signedOut)
        #expect(store.captures.isEmpty)
    }
}
