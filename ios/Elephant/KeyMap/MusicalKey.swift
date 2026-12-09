import Foundation

/// A key like "D minor", and where it sits on the circle of fifths.
/// The server names keys (server/app/transcribe/key.py); this reads those names back.
struct MusicalKey: Hashable {
    enum Mode: String {
        case major, minor
    }

    /// The majors clockwise from C at the top, each a fifth above the last.
    static let majors = ["C", "G", "D", "A", "E", "B", "F♯", "D♭", "A♭", "E♭", "B♭", "F"]
    /// Each major's relative minor, in the same order: A minor sits inside C major.
    static let minors = ["A", "E", "B", "F♯", "C♯", "G♯", "E♭", "B♭", "F", "C", "G", "D"]

    let tonic: String
    let mode: Mode

    /// Reads "D minor" or "F♯ major". Plain "F#" and "Bb" work too. Anything else is nil.
    init?(_ name: String) {
        let parts = name.split(separator: " ")
        guard parts.count == 2, let mode = Mode(rawValue: parts[1].lowercased()) else { return nil }
        let tonic = Self.spelled(String(parts[0]))
        guard Self.names(for: mode).contains(tonic) else { return nil }
        self.tonic = tonic
        self.mode = mode
    }

    private init(tonic: String, mode: Mode) {
        self.tonic = tonic
        self.mode = mode
    }

    /// "D minor", spelled the way the server spells it.
    var name: String { "\(tonic) \(mode.rawValue)" }

    /// "Likely D minor": the key is a best guess from the notes, so it never reads as fact.
    /// A short line can fit more than one key (eval/score_key.py).
    var likelyName: String { "Likely \(name)" }

    /// "Dm" for the inner ring, "D" for the outer.
    var shortName: String { mode == .minor ? "\(tonic)m" : tonic }

    /// Clockwise from the top, 0 to 11. A key and its relative share a position.
    var position: Int { Self.names(for: mode).firstIndex(of: tonic) ?? 0 }

    /// The key with the same notes and the other mode: F major for D minor.
    var relative: MusicalKey {
        let other: Mode = mode == .major ? .minor : .major
        return MusicalKey(tonic: Self.names(for: other)[position], mode: other)
    }

    /// Every key on one ring, clockwise from the top.
    static func ring(_ mode: Mode) -> [MusicalKey] {
        names(for: mode).map { MusicalKey(tonic: $0, mode: mode) }
    }

    private static func names(for mode: Mode) -> [String] {
        mode == .major ? majors : minors
    }

    /// "F#" becomes "F♯" and "Bb" becomes "B♭", so typed names match the circle's.
    private static func spelled(_ tonic: String) -> String {
        guard tonic.count == 2, let letter = tonic.first, let accidental = tonic.last else { return tonic }
        switch accidental {
        case "#": return "\(letter)♯"
        case "b": return "\(letter)♭"
        default: return tonic
        }
    }
}

/// Where each wedge of the circle sits. Angles are in degrees, clockwise from the top.
enum CircleGeometry {
    static let wedgeDegrees = 30.0
    /// Each ring's edges, as a share of the circle's radius: majors outside, minors inside.
    static let majorRing = 0.68...1.0
    static let minorRing = 0.38...0.68

    /// The middle of a position's wedge, as SwiftUI measures angles (0 is to the right, down is 90).
    static func centerAngle(of position: Int) -> Double {
        Double(position) * wedgeDegrees - 90
    }

    /// The key under a tap on a circle of the given size, or nil for the hole in the middle
    /// and the corners outside the rings.
    static func key(at point: CGPoint, in size: CGSize) -> MusicalKey? {
        let radius = min(size.width, size.height) / 2
        guard radius > 0 else { return nil }
        let across = point.x - size.width / 2, down = point.y - size.height / 2
        let distance = (across * across + down * down).squareRoot() / radius
        let mode: MusicalKey.Mode
        if majorRing.contains(distance) {
            mode = .major
        } else if minorRing.contains(distance) {
            mode = .minor
        } else {
            return nil
        }
        // Clockwise from the top, shifted half a wedge so each wedge's middle rounds to itself.
        let fromTop = atan2(down, across) * 180 / .pi + 90 + wedgeDegrees / 2
        let position = Int((fromTop + 360).truncatingRemainder(dividingBy: 360) / wedgeDegrees) % 12
        return MusicalKey.ring(mode)[position]
    }
}
