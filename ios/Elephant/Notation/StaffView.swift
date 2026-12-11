import SwiftUI

/// The notes on a staff, each one shaded by how sure the transcriber is of its pitch and timing.
/// Faint notes are the ones worth a second look.
/// When `tappable`, tapping a note shows what else it might be.
/// Without a tempo, the staff shows pitches only: plain note heads spaced by time.
struct StaffView: View {
    let notes: [Note]
    /// Off in lists, where a tap opens the capture instead.
    var tappable = false
    /// A note drawn in the accent color, such as the one being played.
    var highlighted: Int?
    /// False when no snaps were heard. The notes' lengths are then seconds, not beats.
    var hasTempo = true

    @State private var tapped: TappedNote?

    /// The gap between two staff lines. Everything else is sized from it.
    private let lineSpacing: CGFloat = 10
    /// Horizontal room for one beat.
    private let beatWidth: CGFloat = 36
    /// Room on the left for the clef.
    private let clefWidth: CGFloat = 44
    /// The closest two notes may sit, whatever their timing.
    private var minGap: CGFloat { lineSpacing * 2.6 }

    private var clef: Clef { Clef.best(for: notes) }

    var body: some View {
        Canvas { context, size in
            drawLines(in: &context, width: size.width, bottomLineY: bottomLineY)
            drawClef(in: &context, bottomLineY: bottomLineY)
            for (index, (note, offset)) in zip(notes, positions).enumerated() {
                let centerX = clefWidth + lineSpacing + offset
                let color: Color = index == highlighted || index == tapped?.index ? .accentColor : .primary
                drawNote(note, at: centerX, color: color, in: &context, bottomLineY: bottomLineY)
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture { location in
            let offset = Double(location.x - clefWidth - lineSpacing)
            guard let index = StaffHitTest.note(atX: offset, positions: positions.map(Double.init),
                                                tolerance: Double(minGap) / 2) else { return }
            tapped = TappedNote(index: index)
            Analytics.record(.noteTapped(confidence: notes[index].pitchConfidence))
        }
        .allowsHitTesting(tappable)
        .popover(item: $tapped, attachmentAnchor: .rect(.rect(noteRect(tapped?.index)))) { tapped in
            NoteDetailsView(note: notes[tapped.index])
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement()
        .accessibilityLabel("Staff with \(notes.count) notes: " + notes.map(\.name).joined(separator: ", "))
    }

    private var height: CGFloat { lineSpacing * 14 }

    /// The middle line sits in the middle of the view, so the bottom line is two gaps lower.
    private var bottomLineY: CGFloat { height / 2 + 2 * lineSpacing }

    /// The box around a note's head, for pointing the popover at it.
    private func noteRect(_ index: Int?) -> CGRect {
        guard let index, notes.indices.contains(index) else { return .zero }
        let centerX = clefWidth + lineSpacing + positions[index]
        let centerY = lineY(StaffPosition(midi: notes[index].midi, clef: clef).step, bottomLineY: bottomLineY)
        return CGRect(x: centerX - lineSpacing, y: centerY - lineSpacing, width: lineSpacing * 2,
                      height: lineSpacing * 2)
    }

    /// Each note's distance from the clef, in points.
    private var positions: [CGFloat] {
        StaffSpacing.positions(for: notes, beatWidth: Double(beatWidth), minGap: Double(minGap))
            .map { CGFloat($0) }
    }

    /// Wide enough for the clef, every note, and one beat of breathing room at the end.
    private var width: CGFloat {
        guard let last = notes.last, let lastPosition = positions.last else { return clefWidth + beatWidth }
        let lastLength = max(CGFloat(last.durationBeats) * beatWidth, minGap)
        return clefWidth + lineSpacing + lastPosition + lastLength + beatWidth
    }

    private func lineY(_ step: Int, bottomLineY: CGFloat) -> CGFloat {
        bottomLineY - CGFloat(step) * lineSpacing / 2
    }

    private func drawLines(in context: inout GraphicsContext, width: CGFloat, bottomLineY: CGFloat) {
        for line in 0..<5 {
            let lineYPos = lineY(line * 2, bottomLineY: bottomLineY)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: lineYPos))
            path.addLine(to: CGPoint(x: width, y: lineYPos))
            context.stroke(path, with: .color(.secondary), lineWidth: 1)
        }
    }

    private func drawClef(in context: inout GraphicsContext, bottomLineY: CGFloat) {
        let symbol = Text(clef.symbol).font(.system(size: lineSpacing * 6))
        context.draw(symbol, at: CGPoint(x: clefWidth / 2, y: lineY(4, bottomLineY: bottomLineY)))
    }

    private func drawNote(_ note: Note, at centerX: CGFloat, color: Color, in context: inout GraphicsContext,
                          bottomLineY: CGFloat) {
        let position = StaffPosition(midi: note.midi, clef: clef)
        let centerY = lineY(position.step, bottomLineY: bottomLineY)

        // A copy of the context, so the fade applies to this note only.
        var layer = context
        layer.opacity = NoteShading.opacity(for: note, hasTempo: hasTempo)

        for ledger in position.ledgerSteps {
            let ledgerY = lineY(ledger, bottomLineY: bottomLineY)
            var path = Path()
            path.move(to: CGPoint(x: centerX - lineSpacing, y: ledgerY))
            path.addLine(to: CGPoint(x: centerX + lineSpacing, y: ledgerY))
            layer.stroke(path, with: .color(color), lineWidth: 1)
        }

        // The note head: hollow for half and whole notes, filled for shorter ones.
        let shape = hasTempo ? NoteShape(beats: note.durationBeats) : .pitchOnly
        let headWidth = lineSpacing * 1.3
        let head = Path(ellipseIn: CGRect(x: centerX - headWidth / 2, y: centerY - lineSpacing / 2,
                                          width: headWidth, height: lineSpacing))
        if shape.isHollow {
            layer.stroke(head, with: .color(color), lineWidth: 1.5)
        } else {
            layer.fill(head, with: .color(color))
        }

        if shape.hasStem {
            // The stem points up for notes below the middle line and down for the rest.
            let stemUp = position.step < 4
            let stemX = stemUp ? centerX + headWidth / 2 : centerX - headWidth / 2
            let stemEndY = stemUp ? centerY - lineSpacing * 3.5 : centerY + lineSpacing * 3.5
            var stem = Path()
            stem.move(to: CGPoint(x: stemX, y: centerY))
            stem.addLine(to: CGPoint(x: stemX, y: stemEndY))
            layer.stroke(stem, with: .color(color), lineWidth: 1)
            drawFlags(shape.flags, stemEnd: CGPoint(x: stemX, y: stemEndY), stemUp: stemUp, color: color, in: &layer)
        }

        if shape.isDotted {
            // A dot on a line moves up into the space above, so the line doesn't hide it.
            let dotY = position.step.isMultiple(of: 2) ? centerY - lineSpacing / 2 : centerY
            let dotX = centerX + headWidth / 2 + lineSpacing * 0.6
            let size = lineSpacing * 0.35
            let dot = Path(ellipseIn: CGRect(x: dotX - size / 2, y: dotY - size / 2, width: size, height: size))
            layer.fill(dot, with: .color(color))
        }

        if position.isSharp {
            let sharp = Text("♯").font(.system(size: lineSpacing * 1.6)).foregroundColor(color)
            layer.draw(sharp, at: CGPoint(x: centerX - lineSpacing * 1.5, y: centerY))
        }
    }

    /// Flags curve off the end of the stem toward the note head: one for an eighth note, two
    /// for a sixteenth.
    private func drawFlags(_ count: Int, stemEnd: CGPoint, stemUp: Bool, color: Color,
                           in context: inout GraphicsContext) {
        // Up-stems hang their flags down, down-stems raise them up.
        let direction: CGFloat = stemUp ? 1 : -1
        let (stemX, stemEndY) = (stemEnd.x, stemEnd.y)
        for index in 0..<count {
            let startY = stemEndY + direction * CGFloat(index) * lineSpacing * 0.8
            var flag = Path()
            flag.move(to: CGPoint(x: stemX, y: startY))
            flag.addQuadCurve(to: CGPoint(x: stemX + lineSpacing, y: startY + direction * lineSpacing * 1.8),
                              control: CGPoint(x: stemX + lineSpacing * 0.9, y: startY + direction * lineSpacing * 0.6))
            context.stroke(flag, with: .color(color), lineWidth: 1.5)
        }
    }
}

// Sample notes for the previews: made up, not from the server.
// "Happy Birthday" in G, with two notes the transcriber is unsure about.
private let birthday: [Note] = [
    Note(midi: 67, onsetBeat: 0, durationBeats: 0.75, pitchConfidence: 0.95, timingConfidence: 0.9, alternatives: []),
    Note(midi: 67, onsetBeat: 0.75, durationBeats: 0.25, pitchConfidence: 0.9, timingConfidence: 0.6,
         alternatives: []),
    Note(midi: 69, onsetBeat: 1, durationBeats: 1, pitchConfidence: 0.35, timingConfidence: 0.9,
         alternatives: [68, 70]),
    Note(midi: 67, onsetBeat: 2, durationBeats: 1, pitchConfidence: 0.9, timingConfidence: 0.9, alternatives: []),
    Note(midi: 72, onsetBeat: 3, durationBeats: 1, pitchConfidence: 0.85, timingConfidence: 0.8, alternatives: []),
    Note(midi: 71, onsetBeat: 4, durationBeats: 2, pitchConfidence: 0.5, timingConfidence: 0.7, alternatives: [70, 72])
]

// A low hum, which switches the staff to the bass clef: a dotted quarter, an eighth, a sharp,
// and a whole note on a ledger line.
private let lowHum: [Note] = [
    Note(midi: 48, onsetBeat: 0, durationBeats: 1.5, pitchConfidence: 0.9, timingConfidence: 0.9, alternatives: []),
    Note(midi: 50, onsetBeat: 1.5, durationBeats: 0.5, pitchConfidence: 0.8, timingConfidence: 0.9, alternatives: []),
    Note(midi: 54, onsetBeat: 2, durationBeats: 1, pitchConfidence: 0.4, timingConfidence: 0.9, alternatives: [53, 55]),
    Note(midi: 40, onsetBeat: 3, durationBeats: 4, pitchConfidence: 0.7, timingConfidence: 0.8, alternatives: [])
]

#Preview("Happy Birthday") {
    ScrollView(.horizontal) {
        StaffView(notes: birthday, tappable: true).padding()
    }
}

#Preview("A low hum") {
    ScrollView(.horizontal) {
        StaffView(notes: lowHum).padding()
    }
}

#Preview("No beat heard") {
    ScrollView(.horizontal) {
        StaffView(notes: lowHum, hasTempo: false).padding()
    }
}

/// The note whose details are showing. A wrapper, because a popover needs something Identifiable.
private struct TappedNote: Identifiable {
    let index: Int
    var id: Int { index }
}
