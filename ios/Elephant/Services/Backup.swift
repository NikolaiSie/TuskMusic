import Foundation

/// Copies the phone's captures to the server whenever it can, and brings back any the phone
/// doesn't have. Nothing waits on it: with no network it gives up quietly, and the next run
/// picks up where this one stopped.
@MainActor
struct Backup {
    let store: CaptureStore
    var client = APIClient()

    /// Only one backup at a time, so two triggers close together don't send the same thing twice.
    private static var isRunning = false

    /// Upload new captures, send changes, then fetch what the server has. Returns whether it got
    /// all the way through.
    @discardableResult
    func run() async -> Bool {
        guard !Self.isRunning else { return false }
        Self.isRunning = true
        defer { Self.isRunning = false }
        do {
            try await sendNew()
            try await sendChanges()
            try await fetch()
            return true
        } catch {
            return false
        }
    }

    /// Oldest first, so the server's order matches the phone's if the run is cut short.
    private func sendNew() async throws {
        let waiting = store.captures.filter { store.unsent.contains($0.id) }.reversed()
        for capture in waiting {
            guard let audio = store.audio(for: capture.id) else {
                store.markSent(capture.id) // nothing to send: its recording is gone
                continue
            }
            _ = try await client.upload(audio: audio, id: capture.id, createdAt: capture.createdAt)
            store.markSent(capture.id)
        }
    }

    private func sendChanges() async throws {
        for id in store.changed {
            guard let capture = store.capture(id: id) else {
                store.markChangesSent(id)
                continue
            }
            try await client.sync(capture)
            store.markChangesSent(id)
        }
    }

    private func fetch() async throws {
        var remote: [Capture] = []
        for status in [Capture.Status.inbox, .kept, .trashed] {
            remote += try await client.files(status: status)
        }
        store.merge(remote)
    }
}
