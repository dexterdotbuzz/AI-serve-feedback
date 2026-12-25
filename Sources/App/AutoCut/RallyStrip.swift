import SwiftUI

/// A rally drawn as a stretch of court. White lines mark the player's hits, and the ball shows where playback is.
struct RallyStrip: View {
    let rally: Rally
    /// The stretch that ends up in the video. The rest is drawn in the colour of the surround.
    let used: ClosedRange<Double>?
    /// The length that fills the whole width.
    let longest: Double
    /// Playback position in the original video.
    var playhead: Double?

    var body: some View {
        Canvas { context, size in
            let width = max(40, size.width * CGFloat(rally.duration / max(longest, 1)))
            func x(_ time: Double) -> CGFloat { width * CGFloat((time - rally.start) / max(rally.duration, 0.001)) }
            let whole = CGRect(x: 0, y: 0, width: width, height: size.height)
            context.fill(Path(roundedRect: whole, cornerRadius: 4), with: .color(Court.surround))
            if let used {
                let shown = CGRect(x: x(used.lowerBound), y: 0, width: x(used.upperBound) - x(used.lowerBound), height: size.height).intersection(whole)
                context.fill(Path(roundedRect: shown, cornerRadius: 4), with: .color(Court.ground))
            }
            Court.drawLines(in: whole, hits: rally.shots.map(x), context: context)
            if let playhead { Court.drawBall(at: CGPoint(x: min(max(x(playhead), 5), width - 5), y: size.height / 2), context: context) }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

/// The strip of the rally on screen, with the ball moving along.
struct PlayingRallyStrip: View {
    let rally: Rally
    let part: Montage.Part
    let longest: Double
    @ObservedObject var clock: MontagePlayer.Clock

    var body: some View {
        RallyStrip(rally: rally, used: part.stretch, longest: longest, playhead: part.source.start.seconds + clock.time - part.start)
    }
}

/// The whole edited video as a row of courts. Drag to move the ball.
struct MontageTimeline: View {
    let montage: Montage
    let rallies: [Rally]
    @ObservedObject var clock: MontagePlayer.Clock
    let seek: (Double) -> Void

    private var time: Double { clock.time }

    var body: some View {
        GeometryReader { space in
            Canvas { context, size in
                func x(_ time: Double) -> CGFloat { size.width * CGFloat(time / max(montage.duration, 0.001)) }
                for part in montage.parts {
                    let gap = min(1.5, (x(part.end) - x(part.start)) / 4)
                    let court = CGRect(x: x(part.start) + gap, y: 4, width: x(part.end) - x(part.start) - gap * 2, height: size.height - 8)
                    let isPlaying = time >= part.start && time < part.end
                    context.fill(Path(roundedRect: court, cornerRadius: min(4, court.width / 2)), with: .color(isPlaying ? Court.ground : Court.ground.opacity(0.55)))
                    guard court.width > 24, let rally = rallies.first(where: { $0.id == part.rally }) else { continue }
                    let hits = rally.shots.map { x(part.start + $0 - part.source.start.seconds) }.filter { court.insetBy(dx: 2, dy: 0).minX...court.maxX - 2 ~= $0 }
                    Court.drawLines(in: court, hits: hits, context: context)
                }
                Court.drawBall(at: CGPoint(x: min(max(x(time), 6), size.width - 6), y: size.height / 2), radius: 6, context: context)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { seek(montage.duration * Double(min(max($0.location.x / space.size.width, 0), 1))) })
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("播放位置")
        .accessibilityValue("\(time.clock)，共 \(montage.duration.clock)")
        .accessibilityAdjustableAction { seek(min(max(time + ($0 == .increment ? 5 : -5), 0), montage.duration)) }
    }
}

extension Montage.Part {
    /// What it shows, in the time of the original video.
    var stretch: ClosedRange<Double> { source.start.seconds...source.end.seconds }
}

/// The drawing style shared by everything that shows play over time.
enum Court {
    static let ground = Color(red: 0.13, green: 0.45, blue: 0.33)
    static let surround = Color.white.opacity(0.12)

    static func drawLines(in court: CGRect, hits: [CGFloat], context: GraphicsContext) {
        let inner = court.insetBy(dx: 0, dy: min(4, court.height / 5))
        var sides = Path()
        for y in [inner.minY, inner.maxY] {
            sides.move(to: CGPoint(x: court.minX + 3, y: y))
            sides.addLine(to: CGPoint(x: court.maxX - 3, y: y))
        }
        context.stroke(sides, with: .color(.white.opacity(0.4)), lineWidth: 0.75)
        for x in hits { context.fill(Path(CGRect(x: x - 1, y: inner.minY, width: 2, height: inner.height)), with: .color(.white)) }
    }

    static func drawBall(at point: CGPoint, radius: CGFloat = 5, context: GraphicsContext) {
        let ball = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: ball.insetBy(dx: -1.5, dy: -1.5)), with: .color(CourtStyle.background))
        context.fill(Path(ellipseIn: ball), with: .color(CourtStyle.accent))
    }
}
