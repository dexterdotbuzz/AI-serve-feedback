import SwiftUI

/// Side-view teaching diagrams. Positions are authored illustrations, never measured targets.
struct TeachingPose: View {
    let stage: ServeStage
    let hand: RacketHand

    private struct Pose {
        let head: CGPoint
        let shoulder: CGPoint
        let hip: CGPoint
        let racketArm: [CGPoint]
        let tossArm: [CGPoint]
        let frontLeg: [CGPoint]
        let backLeg: [CGPoint]
        let racket: CGPoint

        init(_ coordinates: [(CGFloat, CGFloat)]) {
            let points = coordinates.map { CGPoint(x: $0.0, y: $0.1) }
            head = points[0]
            shoulder = points[1]
            hip = points[2]
            racketArm = [shoulder, points[3], points[4]]
            tossArm = [shoulder, points[5], points[6]]
            frontLeg = [hip, points[7], points[8], points[8].applying(.init(translationX: 10, y: 0))]
            backLeg = [hip, points[9], points[10], points[10].applying(.init(translationX: 9, y: 0))]
            racket = points[11]
        }
    }

    private var pose: Pose {
        switch stage {
        case .ready: return Pose([(84,46),(79,63),(73,107),(64,85),(95,96),(100,82),(101,94),(88,142),(95,171),(56,142),(50,171),(127,94)])
        case .toss: return Pose([(85,53),(81,70),(72,111),(57,92),(47,80),(99,45),(113,27),(92,143),(102,171),(56,144),(52,171),(41,48)])
        case .trophy: return Pose([(85,55),(77,74),(63,114),(47,75),(48,43),(96,47),(108,29),(89,142),(101,171),(56,144),(42,171),(44,17)])
        case .drive: return Pose([(89,47),(83,66),(68,108),(63,53),(46,81),(100,79),(85,99),(89,141),(99,171),(55,142),(45,170),(31,109)])
        case .reach: return Pose([(90,45),(85,66),(70,111),(96,51),(105,32),(82,92),(67,108),(93,142),(103,171),(55,143),(47,168),(118,14)])
        case .finish: return Pose([(105,54),(96,73),(77,115),(98,99),(75,118),(118,98),(115,116),(102,142),(112,171),(57,142),(39,161),(46,138)])
        }
    }

    var body: some View {
        Canvas { context, size in
            let p = pose
            let scale = min(size.width / 160, size.height / 184)
            func point(_ p: CGPoint) -> CGPoint {
                // The base pose faces image-right, with the right shoulder nearest the racket-side camera.
                let x = hand == .right ? p.x : 160 - p.x
                return CGPoint(x: (size.width - 160 * scale) / 2 + x * scale,
                               y: (size.height - 184 * scale) / 2 + p.y * scale)
            }
            func line(_ points: [CGPoint], _ color: Color, _ width: CGFloat) {
                var path = Path()
                path.addLines(points.map(point))
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
            }
            func circle(_ center: CGPoint, _ radius: CGFloat, _ color: Color) {
                let c = point(center), r = radius * scale
                context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(color))
            }
            let muted = Color(red: 0.53, green: 0.66, blue: 0.60)
            let dim = muted.opacity(0.55)
            let accent = CourtStyle.accent
            line([CGPoint(x: 14, y: 172), CGPoint(x: 146, y: 172)], dim, 1)
            line(p.backLeg, dim, 8)
            line(p.frontLeg, stage == .trophy || stage == .drive ? accent : muted, 8)
            line(p.tossArm, stage == .toss ? accent : dim, 7)
            line([p.hip, p.shoulder], muted, 17)
            circle(p.head, 9, muted)
            let armColor = stage == .toss ? muted : accent
            line(p.racketArm, armColor, 7)
            let wrist = p.racketArm[2]
            line([wrist, p.racket], armColor, 2.5)
            let c = point(p.racket)
            let angle = atan2(point(p.racket).y - point(wrist).y, point(p.racket).x - point(wrist).x)
            let oval = Path(ellipseIn: CGRect(x: -9 * scale, y: -6 * scale, width: 18 * scale, height: 12 * scale))
            let transform = CGAffineTransform(rotationAngle: angle).concatenating(.init(translationX: c.x, y: c.y))
            context.stroke(oval.applying(transform), with: .color(armColor), lineWidth: 1.5 * scale)
            if stage == .toss { circle(CGPoint(x: 116, y: 14), 3.5, accent) }
        }
        .accessibilityLabel("\(hand.title)持拍的一般側面教學圖，\(stage.title)")
    }
}
