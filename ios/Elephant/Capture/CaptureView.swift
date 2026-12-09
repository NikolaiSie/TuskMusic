import AVFAudio
import SwiftUI

/// Snap the beat, hum the line. One button: tap to record, tap to stop.
struct CaptureView: View {
    @State private var micAllowed: Bool?
    @State private var recorder = Recorder()
    @State private var upload = Upload.idle

    private enum Upload {
        case idle, sending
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
            .onChange(of: take) { Task { await send() } }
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
        switch upload {
        case .idle:
            EmptyView()
        case .sending:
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
                    Button("Try Again") { Task { await send() } }
                    Button("Discard", role: .destructive) {
                        recorder.discard()
                        upload = .idle
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    /// Send the take as soon as recording stops. Once the server has it, the phone's copy can go.
    private func send() async {
        guard case .recorded(let file, let seconds) = recorder.state else {
            upload = .idle
            return
        }
        upload = .sending
        let outcome: Upload
        do {
            let capture = try await APIClient().upload(audio: file)
            outcome = .done(capture)
            try? FileManager.default.removeItem(at: file)
            Analytics.record(.captureUploaded(seconds: seconds, snaps: capture.beatOnsets.count))
        } catch {
            outcome = .failed(error.localizedDescription)
            Analytics.record(.captureFailed(error))
        }
        // A new take may have started while this one was on its way.
        if take == file { upload = outcome }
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
}
