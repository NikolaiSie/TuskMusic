import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A capture's notes as a Standard MIDI File, the kind GarageBand and every notation app opens.
/// One track, one beat to a quarter note, at the capture's tempo.
enum MIDIFile {
    /// Ticks per quarter note. 480 is the common choice and divides cleanly into sixteenths.
    static let ticksPerBeat = 480

    static func data(for notes: [Note], tempoBpm: Double?) -> Data {
        var track: [UInt8] = []

        // Tempo, as microseconds per quarter note.
        let microseconds = UInt32((NoteTiming(tempoBpm: tempoBpm).secondsPerBeat * 1_000_000).rounded())
        track += [0x00, 0xFF, 0x51, 0x03] + bigEndian(microseconds, bytes: 3)
        // 4/4, which is what the transcriber assumes.
        track += [0x00, 0xFF, 0x58, 0x04, 0x04, 0x02, 0x18, 0x08]

        var lastTick = 0
        for event in events(for: notes) {
            track += variableLength(event.tick - lastTick)
            lastTick = event.tick
            let pitch = UInt8(clamping: event.midi)
            track += event.isOn ? [0x90, pitch, 100] : [0x80, pitch, 64]
        }
        track += [0x00, 0xFF, 0x2F, 0x00]

        var file: [UInt8] = Array("MThd".utf8) + bigEndian(6, bytes: 4)
        file += [0x00, 0x00, 0x00, 0x01] + bigEndian(UInt32(ticksPerBeat), bytes: 2)
        file += Array("MTrk".utf8) + bigEndian(UInt32(track.count), bytes: 4) + track
        return Data(file)
    }

    /// Note ons and offs in ticks, starting from the first note. At the same tick an off comes
    /// first, so two of the same pitch in a row stay two notes.
    static func events(for notes: [Note]) -> [MIDINoteEvent] {
        guard let start = notes.map(\.onsetBeat).min() else { return [] }
        func tick(_ beat: Double) -> Int { Int(((beat - start) * Double(ticksPerBeat)).rounded()) }
        var events: [MIDINoteEvent] = []
        for note in notes where note.durationBeats > 0 {
            events.append(MIDINoteEvent(tick: tick(note.onsetBeat), isOn: true, midi: note.midi))
            events.append(MIDINoteEvent(tick: tick(note.onsetBeat + note.durationBeats), isOn: false,
                                        midi: note.midi))
        }
        return events.sorted { ($0.tick, $0.isOn ? 1 : 0) < ($1.tick, $1.isOn ? 1 : 0) }
    }

    /// MIDI's variable-length number: seven bits per byte, high bit set on all but the last.
    static func variableLength(_ value: Int) -> [UInt8] {
        var value = max(value, 0)
        var bytes = [UInt8(value & 0x7F)]
        value >>= 7
        while value > 0 {
            bytes.insert(UInt8(value & 0x7F) | 0x80, at: 0)
            value >>= 7
        }
        return bytes
    }

    private static func bigEndian(_ value: UInt32, bytes: Int) -> [UInt8] {
        (0..<bytes).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }
}

/// One note starting or stopping, in ticks from the first note.
struct MIDINoteEvent: Equatable {
    let tick: Int
    let isOn: Bool
    let midi: Int
}

/// What the share sheet hands over: the file is written only when someone picks where it goes.
struct MIDIExport: Transferable {
    let capture: Capture

    /// "Tusk 2026-11-19 1432.mid", so exports sort by when they were hummed.
    var fileName: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "Tusk \(formatter.string(from: capture.createdAt)).mid"
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .midi) { export in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(export.fileName)
            try MIDIFile.data(for: export.capture.notes, tempoBpm: export.capture.tempoBpm).write(to: url)
            Analytics.record(AnalyticsEvent(name: "midi_exported"))
            return SentTransferredFile(url)
        }
    }
}
