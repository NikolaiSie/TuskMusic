import AVFoundation
import Observation

/// When each note starts and stops, in seconds. Pure math, no audio, so it can be tested, and so
/// MIDI export can share it.
struct NoteTiming: Equatable {
    /// Without a tempo from Capture, beats are played at 120 per minute.
    static let defaultTempo = 120.0

    let secondsPerBeat: Double

    init(tempoBpm: Double?) {
        let tempo = tempoBpm.flatMap { $0 > 0 ? $0 : nil } ?? Self.defaultTempo
        secondsPerBeat = 60 / tempo
    }

    /// One on and one off per note, in time order, starting from the first note rather than from
    /// the count-in. Each note stops a little early, so two of the same pitch are heard as two.
    /// `index` is the note's place in `notes`, so it still matches the staff.
    func events(for notes: [Note]) -> [PlaybackEvent] {
        guard let start = notes.map(\.onsetBeat).min() else { return [] }
        var events: [PlaybackEvent] = []
        // A note with no length has nothing to play.
        for (index, note) in notes.enumerated() where note.durationBeats > 0 {
            let onSeconds = (note.onsetBeat - start) * secondsPerBeat
            let length = note.durationBeats * secondsPerBeat
            events.append(PlaybackEvent(seconds: onSeconds, kind: .noteOn, midi: note.midi, index: index))
            events.append(PlaybackEvent(seconds: onSeconds + length * 0.9, kind: .noteOff, midi: note.midi,
                                        index: index))
        }
        // At the same moment, a note stops before the next one starts.
        return events.sorted { ($0.seconds, $0.kind.order) < ($1.seconds, $1.kind.order) }
    }
}

struct PlaybackEvent: Equatable {
    enum Kind: Equatable {
        case noteOn, noteOff

        var order: Int { self == .noteOff ? 0 : 1 }
    }

    let seconds: Double
    let kind: Kind
    let midi: Int
    /// Which note this is, so the staff can light it up.
    let index: Int
}

/// Plays a capture's notes, not its recording, so you hear what the app wrote down.
@MainActor @Observable
final class NotePlayer {
    /// The note sounding now, for the staff to highlight.
    private(set) var current: Int?
    private(set) var isPlaying = false

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let sampler = AVAudioUnitSampler()
    @ObservationIgnored private var task: Task<Void, Never>?

    init() {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
    }

    func play(_ notes: [Note], tempoBpm: Double?) {
        stop()
        let events = NoteTiming(tempoBpm: tempoBpm).events(for: notes)
        guard !events.isEmpty else { return }
        do {
            // Playback, so it is heard with the ring switch on silent.
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch {
            return
        }
        isPlaying = true
        task = Task { [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            for event in events {
                try? await clock.sleep(until: start + .seconds(event.seconds))
                guard let self, !Task.isCancelled else { return }
                self.perform(event)
            }
            self?.finish()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        finish()
    }

    private func perform(_ event: PlaybackEvent) {
        let note = UInt8(clamping: event.midi)
        switch event.kind {
        case .noteOn:
            sampler.startNote(note, withVelocity: 100, onChannel: 0)
            current = event.index
        case .noteOff:
            sampler.stopNote(note, onChannel: 0)
            if current == event.index { current = nil }
        }
    }

    private func finish() {
        // All notes off, in case playback was stopped partway through one.
        for note in UInt8(0)...UInt8(127) {
            sampler.stopNote(note, onChannel: 0)
        }
        if engine.isRunning { engine.stop() }
        current = nil
        isPlaying = false
    }
}
