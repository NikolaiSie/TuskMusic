import Foundation
import Testing

@testable import Elephant

struct RecorderTests {
    @Test func silenceReadsAsZero() {
        #expect(Recorder.level(decibels: -160) == 0)
        #expect(Recorder.level(decibels: -50) == 0)
        #expect(Recorder.level(decibels: -.infinity) == 0)
        #expect(Recorder.level(decibels: .nan) == 0)
    }

    @Test func fullScaleReadsAsOne() {
        #expect(Recorder.level(decibels: 0) == 1)
        #expect(Recorder.level(decibels: 3) == 1)
    }

    @Test func theMeterIsLinearInDecibels() {
        #expect(Recorder.level(decibels: -25) == 0.5)
    }

    @Test func takesAreM4AFilesThatDontCollide() {
        let first = Recorder.newFileURL(now: Date(timeIntervalSince1970: 0))
        let second = Recorder.newFileURL(now: Date(timeIntervalSince1970: 1))
        #expect(first.pathExtension == "m4a")
        #expect(first != second)
        #expect(!first.lastPathComponent.contains(":"))
    }

    @Test func elapsedTimeReadsLikeAClock() {
        #expect(CaptureView.elapsed(6.4) == "0:06")
        #expect(CaptureView.elapsed(75) == "1:15")
    }
}
