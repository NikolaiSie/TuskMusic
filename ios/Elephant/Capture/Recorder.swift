import AVFAudio
import Foundation
import Observation

/// Records one capture to an .m4a file: snaps first, then the hum.
@MainActor @Observable
final class Recorder {
    enum State: Equatable {
        case idle
        case recording(started: Date)
        case recorded(URL, seconds: TimeInterval)
        case failed(String)
    }

    /// Long enough for a phrase, short enough that a forgotten recording stays small.
    static let maxSeconds: TimeInterval = 30

    /// AAC, mono, 44.1 kHz: what the server decodes, about 16 KB a second.
    static let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
    ]

    private(set) var state: State = .idle
    /// The input level, 0...1, for the meter. Updated while recording.
    private(set) var level: Double = 0

    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    func start() {
        do {
            let session = AVAudioSession.sharedInstance()
            // Measurement mode turns off the voice processing (gain control, noise
            // suppression) that smears snaps and bends pitch.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: Self.newFileURL(), settings: Self.settings)
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: Self.maxSeconds) else {
                state = .failed("The microphone didn't start.")
                return
            }
            self.recorder = recorder
            state = .recording(started: .now)
            meter()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        guard let recorder else { return }
        let seconds = recorder.currentTime
        recorder.stop()
        meterTask?.cancel()
        level = 0
        self.recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .recorded(recorder.url, seconds: seconds)
    }

    /// Throw the take away and go back to idle.
    func discard() {
        if case .recorded(let url, _) = state {
            try? FileManager.default.removeItem(at: url)
        }
        state = .idle
    }

    private func meter() {
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let recorder = self.recorder else { return }
                if !recorder.isRecording {
                    self.stop()  // hit maxSeconds
                    return
                }
                recorder.updateMeters()
                self.level = Self.level(decibels: recorder.averagePower(forChannel: 0))
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Average power in dBFS (-160...0) to a meter position. -50 dB and below reads as
    /// silence; the scale is linear in dB above that, which is how loudness is heard.
    nonisolated static func level(decibels: Float) -> Double {
        let floor: Float = -50
        guard decibels.isFinite, decibels > floor else { return 0 }
        return Double(min(1, (decibels - floor) / -floor))
    }

    nonisolated static func newFileURL(now: Date = .now) -> URL {
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        return FileManager.default.temporaryDirectory.appending(path: "capture-\(stamp).m4a")
    }
}
