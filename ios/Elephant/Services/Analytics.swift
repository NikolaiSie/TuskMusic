import Foundation

/// One thing a person did, for the analytics page. Properties are counts and short enums only,
/// never free text.
struct AnalyticsEvent: Encodable, Equatable {
    enum Value: Encodable, Equatable {
        case number(Double)
        case text(String)

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .number(let number): try container.encode(number)
            case .text(let text): try container.encode(text)
            }
        }
    }

    let name: String
    var properties: [String: Value] = [:]

    static let appOpened = AnalyticsEvent(name: "app_opened")
    static let captureStarted = AnalyticsEvent(name: "capture_started")
    static let captureKept = AnalyticsEvent(name: "capture_kept")
    static let captureTrashed = AnalyticsEvent(name: "capture_trashed")

    /// A take was read into notes, on the phone.
    static func captureTranscribed(seconds: TimeInterval, snaps: Int) -> AnalyticsEvent {
        AnalyticsEvent(name: "capture_transcribed", properties: [
            "seconds": .number(seconds.rounded()),
            "snaps": .number(Double(snaps))
        ])
    }

    /// Why it failed, as one of two words: an error's own message is free text.
    static func captureFailed(_ error: Error) -> AnalyticsEvent {
        AnalyticsEvent(name: "capture_failed", properties: [
            "reason": .text(error is URLError ? "network" : "phone")
        ])
    }
}

enum Analytics {
    /// Fire and forget. Analytics never blocks the app, so a failed event, or one sent with no
    /// network, is dropped. Nothing is sent for someone using the app without an account.
    static func record(_ event: AnalyticsEvent) {
        guard Login.mayUseServer else { return }
        Task { try? await APIClient().record(event) }
    }
}
