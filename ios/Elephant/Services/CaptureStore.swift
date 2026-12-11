import Foundation
import Observation

/// Every capture, kept on the phone: the source of truth, so the app works with no network.
/// The server is a backup (`Backup`), filled in whenever the phone is online. Each account has
/// its own folder, so a second person signing in on the phone never sees, or backs up, the
/// first one's captures.
///
/// On disk: `captures.json` (the captures and what is still to back up) and one `<id>.m4a`
/// per recording made on this phone.
@MainActor @Observable
final class CaptureStore {
    /// Newest first.
    private(set) var captures: [Capture] = []
    /// Made on this phone and not yet on the server.
    private(set) var unsent: Set<Capture.ID> = []
    /// On the server, but changed here since: a new status, name or key still to send.
    private(set) var changed: Set<Capture.ID> = []
    /// Goes up with every change, so the app can back up after one.
    private(set) var revision = 0
    /// Whether a `Backup` of this store is under way.
    @ObservationIgnored var isBackingUp = false

    let folder: URL

    private struct Saved: Codable {
        var captures: [Capture]
        var unsent: Set<Capture.ID>
        var changed: Set<Capture.ID>
    }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: index),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            captures = saved.captures
            unsent = saved.unsent
            changed = saved.changed
        }
    }

    /// Whose captures they are when no one is signed in.
    static let noAccount = "local"

    /// The folder for one account's captures, or for using the app with no account.
    static func folder(for owner: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let safe = owner.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        return support.appending(path: "Captures/\(safe)", directoryHint: .isDirectory)
    }

    private var index: URL { folder.appending(path: "captures.json") }

    func captures(status: Capture.Status) -> [Capture] { captures.filter { $0.status == status } }

    func capture(id: Capture.ID) -> Capture? { captures.first { $0.id == id } }

    /// The recording, if it was made on this phone.
    func audio(for id: Capture.ID) -> URL? {
        let file = folder.appending(path: "\(id).m4a")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Keep a new take: move its file into the store, read the notes off it on the phone, and
    /// save. It goes into New and waits for the next backup.
    func add(take: URL, at moment: Date = .now,
             transcribe: @escaping @Sendable (URL) -> Transcriber.Transcription = { Transcriber.transcribe($0) })
        async throws -> Capture {
        let id = UUID().uuidString.lowercased()
        let file = folder.appending(path: "\(id).m4a")
        try FileManager.default.moveItem(at: take, to: file)
        let heard = await Task.detached(priority: .userInitiated) { transcribe(file) }.value
        let capture = Capture(id: id, createdAt: moment, name: nil, status: .inbox, tempoBpm: heard.tempoBpm,
                              beatOnsets: heard.beatOnsets, key: heard.key, keyCorrected: false, notes: heard.notes)
        captures.insert(capture, at: 0)
        unsent.insert(id)
        save()
        return capture
    }

    /// Keep it, trash it, or bring it back.
    func move(_ id: Capture.ID, to status: Capture.Status) {
        update(id) { $0.status = status }
    }

    /// Name it, or pass nil (or only spaces) to go back to showing the date.
    func rename(_ id: Capture.ID, to name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.name = trimmed?.isEmpty == false ? trimmed : nil }
    }

    /// Replace the detected key with the one the person says it is.
    func correctKey(_ id: Capture.ID, to key: MusicalKey) {
        update(id) {
            $0.key = key.name
            $0.keyCorrected = true
        }
    }

    private func update(_ id: Capture.ID, _ change: (inout Capture) -> Void) {
        guard let index = captures.firstIndex(where: { $0.id == id }) else { return }
        change(&captures[index])
        if !unsent.contains(id) { changed.insert(id) }
        save()
    }

    /// Forget every capture and recording on this phone, for a deleted account.
    func deleteEverything() {
        captures = []
        unsent = []
        changed = []
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Take in the captures made without an account, now that someone has signed in: they become
    /// this account's and wait for its backup, and the other store is emptied.
    func adopt(_ other: CaptureStore) {
        guard other.folder.standardizedFileURL != folder.standardizedFileURL, !other.captures.isEmpty else { return }
        for capture in other.captures where self.capture(id: capture.id) == nil {
            if let audio = other.audio(for: capture.id) {
                try? FileManager.default.moveItem(at: audio, to: folder.appending(path: "\(capture.id).m4a"))
            }
            captures.append(capture)
            unsent.insert(capture.id)
        }
        captures.sort { $0.createdAt > $1.createdAt }
        save()
        other.deleteEverything()
    }

    // MARK: Backup's side

    /// The server has the recording now. If the person already moved, named or re-keyed it,
    /// that still has to go.
    func markSent(_ id: Capture.ID) {
        unsent.remove(id)
        if let capture = capture(id: id),
           capture.status != .inbox || capture.name != nil || capture.keyCorrected == true {
            changed.insert(id)
        }
        save(quietly: true)
    }

    /// The server has this capture's latest status, name and key.
    func markChangesSent(_ id: Capture.ID) {
        changed.remove(id)
        save(quietly: true)
    }

    /// What the server holds. A capture this phone doesn't have (made on another phone, or
    /// before a reinstall) is added; one changed elsewhere takes the server's status, name and
    /// key, unless it was also changed here and that hasn't gone up yet.
    func merge(_ remote: [Capture]) {
        var touched = false
        for incoming in remote {
            if let index = captures.firstIndex(where: { $0.id == incoming.id }) {
                let id = incoming.id
                guard !changed.contains(id), !unsent.contains(id) else { continue }
                let local = captures[index]
                if local.status != incoming.status || local.name != incoming.name || local.key != incoming.key
                    || (local.keyCorrected ?? false) != (incoming.keyCorrected ?? false) {
                    captures[index].status = incoming.status
                    captures[index].name = incoming.name
                    captures[index].key = incoming.key
                    captures[index].keyCorrected = incoming.keyCorrected
                    touched = true
                }
            } else {
                captures.append(incoming)
                touched = true
            }
        }
        guard touched else { return }
        captures.sort { $0.createdAt > $1.createdAt }
        save(quietly: true)
    }

    /// Write it all down. `quietly` is for the backup's own bookkeeping, which mustn't set off
    /// another backup.
    private func save(quietly: Bool = false) {
        let saved = Saved(captures: captures, unsent: unsent, changed: changed)
        if let data = try? JSONEncoder().encode(saved) {
            try? data.write(to: index, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if !quietly { revision += 1 }
    }
}
