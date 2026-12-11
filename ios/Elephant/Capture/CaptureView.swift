import AVFAudio
import SwiftUI

/// Snap the beat, hum the line. One button: tap to record, tap to stop. The notes are read on
/// the phone, so this works with no network; the capture is backed up later.
struct CaptureView: View {
    @Environment(CaptureStore.self) private var store
    @State private var micAllowed: Bool?
    @State private var recorder = Recorder()
    @State private var reading = Reading.idle

    private enum Reading {
        case idle, working
        case done(Capture)
        case failed(String)
    }

    /// The take waiting on the phone, if there is one.
    private var take: URL? {
        if case .recorded(let url, _) = recorder.state { return url }
        return nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                RecordButton(isRecording: recorder.isRecording, level: recorder.level) {
                    if recorder.isRecording {
                        recorder.stop()
                    } else {
                        recorder.start()
                        Analytics.record(.captureStarted)
                    }
                }
                .disabled(micAllowed != true)
                status
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                result
                Spacer()
            }
            .navigationTitle("Capture")
            .task { micAllowed = await AVAudioApplication.requestRecordPermission() }
            .onChange(of: take) { Task { await read() } }
        }
    }

    @ViewBuilder private var status: some View {
        switch (micAllowed, recorder.state) {
        case (.none, _):
            Text("Asking for the microphone…")
        case (.some(false), _):
            Text("Tusk needs the microphone. Turn it on in Settings.")
        case (_, .idle):
            Text("Snap four times, then hum.")
        case (_, .recording(let started)):
            TimelineView(.periodic(from: started, by: 0.1)) { context in
                Text(Self.elapsed(context.date.timeIntervalSince(started)))
                    .monospacedDigit()
            }
        case (_, .recorded(_, let seconds)):
            Text("Got it: \(Self.elapsed(seconds)).")
        case (_, .failed(let reason)):
            Text(reason)
        }
    }

    @ViewBuilder private var result: some View {
        switch reading {
        case .idle:
            EmptyView()
        case .working:
            ProgressView("Finding the notes…")
        case .done(let capture) where capture.notes.isEmpty:
            Text("No notes heard. Try humming a little closer.")
                .foregroundStyle(.secondary)
        case .done(let capture):
            ScrollView(.horizontal) {
                StaffView(notes: capture.notes)
                    .padding(.horizontal)
            }
        case .failed(let reason):
            VStack(spacing: 12) {
                Text(reason)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Try Again") { Task { await read() } }
                    Button("Discard", role: .destructive) {
                        recorder.discard()
                        reading = .idle
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    /// Read the notes as soon as recording stops. The store keeps the take from here on.
    private func read() async {
        guard case .recorded(let file, let seconds) = recorder.state else {
            reading = .idle
            return
        }
        reading = .working
        let outcome: Reading
        do {
            let capture = try await store.add(take: file)
            outcome = .done(capture)
            Analytics.record(.captureTranscribed(seconds: seconds, snaps: capture.beatOnsets.count))
        } catch {
            outcome = .failed("Couldn't keep that recording. \(error.localizedDescription)")
            Analytics.record(.captureFailed(error))
        }
        // A new take may have started while this one was being read.
        if take == file { reading = outcome }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1)))
    }
}

/// The big circle. A ring around it swells with the input level while recording.
private struct RecordButton: View {
    let isRecording: Bool
    let level: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(.tint.opacity(0.3), lineWidth: 6)
                    .scaleEffect(1 + 0.25 * level)
                    .animation(.easeOut(duration: 0.1), value: level)
                Circle()
                    .fill(isRecording ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                    .padding(12)
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.white)
            }
            .frame(width: 140, height: 140)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "Stop recording" : "Record")
    }
}

#Preview {
    CaptureView()
        .environment(CaptureStore(folder: CaptureStore.folder(for: "preview")))
}
