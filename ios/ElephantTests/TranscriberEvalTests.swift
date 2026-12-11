import Foundation
import Testing
@testable import Elephant

/// Runs the phone's transcriber over every fragment in eval/fragments and writes what it heard
/// to eval/swift-out/, for `eval/score.py --predictions` to score exactly as it scores the
/// Python. Slow, so it runs only from `make ios-eval`, which sets TUSK_EVAL.
struct TranscriberEvalTests {
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TUSK_EVAL"] != nil))
    func transcribesEveryFragment() throws {
        let fragments = Self.repo.appending(path: "eval/fragments")
        let output = Self.repo.appending(path: "eval/swift-out")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let recordings = try FileManager.default.contentsOfDirectory(at: fragments, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "m4a" }
        #expect(!recordings.isEmpty)
        for recording in recordings {
            let result = Transcriber.transcribe(recording)
            let heard: [String: Any] = [
                "tempoBpm": result.tempoBpm as Any,
                "key": result.key as Any,
                "notes": result.notes.map { ["midi": $0.midi, "onsetBeat": $0.onsetBeat,
                                              "durationBeats": $0.durationBeats] }
            ]
            let data = try JSONSerialization.data(withJSONObject: heard, options: [.sortedKeys, .prettyPrinted])
            let name = recording.deletingPathExtension().lastPathComponent
            try data.write(to: output.appending(path: "\(name).json"))
        }
    }
}
