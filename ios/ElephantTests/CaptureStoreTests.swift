import Foundation
import Testing
@testable import Elephant

/// The phone's own copy of every capture: kept, changed and reloaded with no network.
@MainActor
struct CaptureStoreTests {
    nonisolated static let heard = Transcriber.Transcription(
        tempoBpm: 96, beatOnsets: [0, 0.625],
        notes: [Note(midi: 62, onsetBeat: 4, durationBeats: 1, pitchConfidence: 0.9, timingConfidence: 0.8,
                     alternatives: [])],
        key: "D minor")

    static func folder() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "store-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func take() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "take-\(UUID().uuidString).m4a")
        try Data("hum".utf8).write(to: file)
        return file
    }

    static func add(to store: CaptureStore, at moment: Date = .now) async throws -> Capture {
        try await store.add(take: take(), at: moment) { _ in heard }
    }

    @Test func aTakeIsReadAndKeptOnThePhone() async throws {
        let store = CaptureStore(folder: Self.folder())
        let take = try Self.take()
        let capture = try await store.add(take: take) { _ in Self.heard }
        #expect(capture.notes.map(\.midi) == [62])
        #expect(capture.key == "D minor")
        #expect(capture.status == .inbox)
        #expect(store.captures(status: .inbox) == [capture])
        #expect(store.unsent == [capture.id])
        #expect(store.audio(for: capture.id) != nil)
        #expect(!FileManager.default.fileExists(atPath: take.path)) // moved, not copied
    }

    @Test func everythingIsThereAfterARelaunch() async throws {
        let folder = Self.folder()
        let store = CaptureStore(folder: folder)
        let capture = try await Self.add(to: store)
        store.rename(capture.id, to: "Chorus")
        store.move(capture.id, to: .kept)
        let reopened = CaptureStore(folder: folder)
        #expect(reopened.capture(id: capture.id)?.name == "Chorus")
        #expect(reopened.captures(status: .kept).map(\.id) == [capture.id])
        #expect(reopened.unsent == [capture.id])
    }

    @Test func aNameIsTrimmedAndABlankOneIsNone() async throws {
        let store = CaptureStore(folder: Self.folder())
        let capture = try await Self.add(to: store)
        store.rename(capture.id, to: "  Hook ")
        #expect(store.capture(id: capture.id)?.name == "Hook")
        store.rename(capture.id, to: "   ")
        #expect(store.capture(id: capture.id)?.name == nil)
    }

    @Test func aKeyThePersonSetIsMarkedAsTheirs() async throws {
        let store = CaptureStore(folder: Self.folder())
        let capture = try await Self.add(to: store)
        store.correctKey(capture.id, to: try #require(MusicalKey("F# major")))
        #expect(store.capture(id: capture.id)?.key == "F♯ major")
        #expect(store.capture(id: capture.id)?.keyCorrected == true)
    }

    @Test func newestFirst() async throws {
        let store = CaptureStore(folder: Self.folder())
        let older = try await Self.add(to: store, at: Date(timeIntervalSince1970: 100))
        let newer = try await Self.add(to: store, at: Date(timeIntervalSince1970: 200))
        #expect(store.captures.map(\.id) == [newer.id, older.id])
    }

    @Test func changesWaitOnlyForCapturesTheServerHas() async throws {
        let store = CaptureStore(folder: Self.folder())
        let capture = try await Self.add(to: store)
        store.move(capture.id, to: .kept)
        #expect(store.changed.isEmpty) // its upload will carry it
        store.markSent(capture.id)
        #expect(store.unsent.isEmpty)
        #expect(store.changed == [capture.id]) // kept before it was sent: still to say so
        store.markChangesSent(capture.id)
        store.rename(capture.id, to: "Verse")
        #expect(store.changed == [capture.id])
    }

    @Test func onlyRealChangesStartABackup() async throws {
        let store = CaptureStore(folder: Self.folder())
        let capture = try await Self.add(to: store)
        let before = store.revision
        store.markSent(capture.id)
        store.merge([])
        #expect(store.revision == before)
        store.move(capture.id, to: .kept)
        #expect(store.revision == before + 1)
    }

    @Test func eachAccountHasItsOwnFolder() {
        #expect(CaptureStore.folder(for: "mira") != CaptureStore.folder(for: "jacob"))
        #expect(CaptureStore.folder(for: "../x").lastPathComponent == "---x")
    }

    @Test func mergeBringsBackWhatThisPhoneLacksAndTakesOtherPhonesChanges() async throws {
        let store = CaptureStore(folder: Self.folder())
        let mine = try await Self.add(to: store)
        store.markSent(mine.id)
        var renamedElsewhere = mine
        renamedElsewhere.name = "From the iPad"
        let other = Capture(id: "other", createdAt: .distantPast, name: nil, status: .kept, tempoBpm: nil,
                        beatOnsets: [], key: nil, keyCorrected: false, notes: [])
        store.merge([renamedElsewhere, other])
        #expect(store.capture(id: mine.id)?.name == "From the iPad")
        #expect(store.captures.map(\.id) == [mine.id, "other"])
        #expect(store.audio(for: "other") == nil)
    }

    @Test func mergeNeverUndoesAChangeNotYetSent() async throws {
        let store = CaptureStore(folder: Self.folder())
        let capture = try await Self.add(to: store)
        store.markSent(capture.id)
        let stale = try #require(store.capture(id: capture.id))
        store.move(capture.id, to: .trashed)
        store.merge([stale])
        #expect(store.capture(id: capture.id)?.status == .trashed)
    }
}
