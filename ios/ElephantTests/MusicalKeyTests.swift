import Foundation
import Testing
@testable import Elephant

/// Key names from the server land on the right wedge of the circle of fifths.
struct MusicalKeyTests {
    @Test(arguments: [("C major", 0), ("G major", 1), ("F♯ major", 6), ("D♭ major", 7), ("F major", 11),
                      ("A minor", 0), ("D minor", 11), ("C♯ minor", 4), ("E♭ minor", 6)])
    func placesKeysOnTheCircle(name: String, position: Int) {
        #expect(MusicalKey(name)?.position == position)
    }

    @Test func readsTheServersSpelling() throws {
        let key = try #require(MusicalKey("D minor"))
        #expect(key.tonic == "D")
        #expect(key.mode == .minor)
        #expect(key.name == "D minor")
        #expect(key.shortName == "Dm")
    }

    @Test func callsTheKeyAGuess() {
        #expect(MusicalKey("D minor")?.likelyName == "Likely D minor")
        #expect(MusicalKey("F# major")?.likelyName == "Likely F♯ major")
    }

    @Test func readsPlainSharpsAndFlats() {
        #expect(MusicalKey("F# minor") == MusicalKey("F♯ minor"))
        #expect(MusicalKey("Bb major") == MusicalKey("B♭ major"))
    }

    @Test func pairsEachKeyWithItsRelative() {
        #expect(MusicalKey("D minor")?.relative == MusicalKey("F major"))
        #expect(MusicalKey("C major")?.relative == MusicalKey("A minor"))
        #expect(MusicalKey("E♭ minor")?.relative == MusicalKey("F♯ major"))
    }

    @Test(arguments: ["", "D", "D dorian", "H major", "F♯ major key", "C♯ major"])
    func refusesWhatIsNotAKeyOnTheCircle(name: String) {
        #expect(MusicalKey(name) == nil)
    }

    @Test func everyRingHasTwelveDistinctKeys() {
        for mode in [MusicalKey.Mode.major, .minor] {
            let ring = MusicalKey.ring(mode)
            #expect(ring.count == 12)
            #expect(Set(ring).count == 12)
            #expect(ring.map(\.position) == Array(0..<12))
        }
    }

    @Test func eachKeyIsAFifthFromTheNext() {
        // Walking the outer ring clockwise climbs a fifth (seven semitones) each step.
        let semitone = ["C": 0, "D♭": 1, "D": 2, "E♭": 3, "E": 4, "F": 5, "F♯": 6, "G": 7, "A♭": 8, "A": 9,
                        "B♭": 10, "B": 11]
        let steps = MusicalKey.majors.map { semitone[$0] ?? -1 }
        for (here, next) in zip(steps, steps.dropFirst() + [steps[0]]) {
            #expect((next - here + 12) % 12 == 7)
        }
    }

    /// A point `radius` from the middle of a 200-point circle, `degrees` clockwise from the top.
    private func point(_ radius: Double, _ degrees: Double) -> CGPoint {
        let radians = (degrees - 90) * .pi / 180
        return CGPoint(x: 100 + radius * cos(radians), y: 100 + radius * sin(radians))
    }

    @Test(arguments: [(0.0, "C major"), (90, "A major"), (180, "F♯ major"), (330, "F major"),
                      (14, "C major"), (16, "G major")])
    func aTapOnTheOuterRingPicksAMajor(degrees: Double, name: String) {
        let size = CGSize(width: 200, height: 200)
        #expect(CircleGeometry.key(at: point(84, degrees), in: size) == MusicalKey(name))
    }

    @Test(arguments: [(0.0, "A minor"), (270, "C minor"), (330, "D minor")])
    func aTapOnTheInnerRingPicksAMinor(degrees: Double, name: String) {
        let size = CGSize(width: 200, height: 200)
        #expect(CircleGeometry.key(at: point(53, degrees), in: size) == MusicalKey(name))
    }

    @Test func aTapInTheMiddleOrOutsideTheRingsPicksNothing() {
        let size = CGSize(width: 200, height: 200)
        #expect(CircleGeometry.key(at: CGPoint(x: 100, y: 100), in: size) == nil)
        #expect(CircleGeometry.key(at: CGPoint(x: 5, y: 5), in: size) == nil)
        #expect(CircleGeometry.key(at: .zero, in: .zero) == nil)
    }

    @Test func aWideViewKeepsTheCircleInItsMiddle() {
        // 300 by 200: the circle is 200 across, centered at (150, 100).
        let tap = CGPoint(x: 150, y: 16)
        #expect(CircleGeometry.key(at: tap, in: CGSize(width: 300, height: 200)) == MusicalKey("C major"))
    }

    @Test func putsCAtTheTopAndGoesClockwise() {
        #expect(CircleGeometry.centerAngle(of: 0) == -90)
        #expect(CircleGeometry.centerAngle(of: 3) == 0)
        #expect(CircleGeometry.centerAngle(of: 6) == 90)
    }
}
