import SwiftUI

/// The circle of fifths: majors on the outer ring, their relative minors inside.
/// The key is lit in the accent color and its relative is tinted, since they share their notes.
/// With `onPick`, tapping a wedge reports its key.
struct CircleOfFifthsView: View {
    let key: MusicalKey?
    var onPick: ((MusicalKey) -> Void)?

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let side = min(size.width, size.height)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = side / 2 - 1
                let major = CircleGeometry.majorRing, minor = CircleGeometry.minorRing
                drawRing(.major, radii: outer * major.lowerBound...outer * major.upperBound, center: center,
                         fontSize: side * 0.06, in: &context)
                drawRing(.minor, radii: outer * minor.lowerBound...outer * minor.upperBound, center: center,
                         fontSize: side * 0.045, in: &context)
            }
            .onTapGesture { location in
                if let onPick, let picked = CircleGeometry.key(at: location, in: proxy.size) {
                    onPick(picked)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(key.map { "Circle of fifths with \($0.name) highlighted" } ?? "Circle of fifths, no key")
    }

    private func drawRing(_ mode: MusicalKey.Mode, radii: ClosedRange<CGFloat>, center: CGPoint,
                          fontSize: CGFloat, in context: inout GraphicsContext) {
        let innerRadius = radii.lowerBound, outerRadius = radii.upperBound
        for ringKey in MusicalKey.ring(mode) {
            let middleAngle = CircleGeometry.centerAngle(of: ringKey.position)
            let half = CircleGeometry.wedgeDegrees / 2
            let wedge = wedgePath(center: center, inner: innerRadius, outer: outerRadius,
                                  from: .degrees(middleAngle - half), to: .degrees(middleAngle + half))
            let isKey = ringKey == key
            let isRelative = ringKey == key?.relative
            context.fill(wedge, with: .color(wedgeColor(isKey: isKey, isRelative: isRelative)))
            context.stroke(wedge, with: .color(.gray.opacity(0.4)), lineWidth: 1)

            let labelRadius = (innerRadius + outerRadius) / 2
            let radians = middleAngle * .pi / 180
            let point = CGPoint(x: center.x + labelRadius * cos(radians), y: center.y + labelRadius * sin(radians))
            let label = Text(ringKey.shortName)
                .font(.system(size: fontSize, weight: isKey ? .bold : .regular))
                .foregroundStyle(isKey ? Color.white : Color.primary)
            context.draw(label, at: point)
        }
    }

    private func wedgeColor(isKey: Bool, isRelative: Bool) -> Color {
        if isKey { return .accentColor }
        if isRelative { return .accentColor.opacity(0.25) }
        return .gray.opacity(0.08)
    }

    /// One wedge of a ring: out along the outer arc, back along the inner one.
    private func wedgePath(center: CGPoint, inner: CGFloat, outer: CGFloat, from start: Angle, to end: Angle) -> Path {
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

#Preview("D minor") {
    CircleOfFifthsView(key: MusicalKey("D minor")).padding()
}

#Preview("No key") {
    CircleOfFifthsView(key: nil).padding()
}
