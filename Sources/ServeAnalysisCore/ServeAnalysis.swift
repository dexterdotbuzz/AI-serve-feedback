import Foundation
import CoreMedia

enum RacketHand: String, Codable, CaseIterable, Identifiable {
    case right, left
    var id: String { rawValue }
    var title: String { self == .right ? "右手" : "左手" }
    var other: RacketHand { self == .right ? .left : .right }
    func joint(_ part: String) -> String { rawValue + part }
}

enum CameraAngle: String, Codable, CaseIterable, Identifiable {
    case side, rear
    var id: String { rawValue }
    var title: String { self == .side ? "持拍側面" : "後方" }
}

struct PosePoint: Codable, Equatable {
    let x: Double
    let y: Double
    var confidence: Double = 1

    func distance(to other: PosePoint) -> Double { hypot(x - other.x, y - other.y) }
}

struct PoseFrame: Codable {
    let time: Double
    let width: Double
    let height: Double
    let joints: [String: PosePoint]
    var multiplePeople: Bool? = nil
    var timestampValue: Int64? = nil
    var timestampTimescale: Int32? = nil

    var presentationTime: CMTime {
        if let timestampValue, let timestampTimescale, timestampTimescale > 0 {
            return CMTime(value: timestampValue, timescale: timestampTimescale)
        }
        guard time.isFinite, time >= 0, time < Double(Int64.max) / 1_000_000_000 else { return .invalid }
        // Legacy reports only have seconds. Never truncate just before a frame boundary.
        return CMTime(value: Int64(ceil(time * 1_000_000_000)), timescale: 1_000_000_000)
    }

    /// Vision normalizes the two axes separately. Restore the aspect ratio before geometry.
    func point(_ name: String) -> PosePoint? {
        guard width > 0, height > 0, let p = joints[name], p.confidence >= 0.5,
              p.x.isFinite, p.y.isFinite, (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
        return PosePoint(x: p.x * width / height, y: p.y, confidence: p.confidence)
    }

    func midpoint(_ a: String, _ b: String) -> PosePoint? {
        guard let a = point(a), let b = point(b) else { return nil }
        return PosePoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, confidence: min(a.confidence, b.confidence))
    }

    var torso: Double? {
        guard let shoulder = midpoint("leftShoulder", "rightShoulder"),
              let hip = midpoint("leftHip", "rightHip") else { return nil }
        let length = shoulder.distance(to: hip)
        return length > 0.035 ? length : nil
    }

    func angle(_ a: String, _ b: String, _ c: String) -> Double? {
        guard let a = point(a), let b = point(b), let c = point(c) else { return nil }
        return Self.angle(a, b, c)
    }

    static func angle(_ a: PosePoint, _ b: PosePoint, _ c: PosePoint) -> Double? {
        let ab = a.distance(to: b), cb = c.distance(to: b)
        guard ab > 0.0001, cb > 0.0001 else { return nil }
        let dot = (a.x - b.x) * (c.x - b.x) + (a.y - b.y) * (c.y - b.y)
        return acos(max(-1, min(1, dot / (ab * cb)))) * 180 / .pi
    }

    func reach(_ hand: RacketHand) -> Double? {
        guard let wrist = point(hand.joint("Wrist")), let hip = midpoint("leftHip", "rightHip"),
              let torso else { return nil }
        return (wrist.y - hip.y) / torso
    }

    func wristAboveShoulder(_ hand: RacketHand) -> Double? {
        guard let wrist = point(hand.joint("Wrist")), let shoulder = point(hand.joint("Shoulder")),
              let torso else { return nil }
        return (wrist.y - shoulder.y) / torso
    }

    func elbow(_ hand: RacketHand) -> Double? {
        angle(hand.joint("Shoulder"), hand.joint("Elbow"), hand.joint("Wrist"))
    }
}

struct ServeEvidence: Codable, Identifiable {
    var id: String { String(format: "%.3f", contact.time) }
    let ready: PoseFrame
    let trophy: PoseFrame
    let contact: PoseFrame
    let finish: PoseFrame
    let elbowAngle: Double?
    let kneeAngle: Double?
    let reachHeight: Double
    let confidence: Double
    var imageNames: [String] = []
    var phases: [PoseFrame] { [ready, trophy, contact, finish] }
    static let phaseTitles = ["準備", "獎盃姿勢", "推估觸球", "隨揮"]
}

struct CoachingTip: Identifiable {
    let id: String
    let title: String
    let observation: String
    let reason: String
    let cue: String
    let drill: String
    let serveIDs: [String]
}

struct SessionReport: Codable, Identifiable {
    var schemaVersion = 1
    var methodVersion = "servescope-1.0"
    var id = UUID()
    var date = Date()
    let hand: RacketHand
    let cameraAngle: CameraAngle
    let duration: Double
    let analyzedFrames: Int
    let readableFrames: Int
    let multiplePersonFrames: Int
    var serves: [ServeEvidence]
    var videoFileName: String?

    var coverage: Double { analyzedFrames > 0 ? Double(readableFrames) / Double(analyzedFrames) : 0 }
    var reliableServes: [ServeEvidence] { serves.filter { $0.confidence >= 0.7 } }
    var hasRepeatableEvidence: Bool { reliableServes.count >= 3 }
    var measuredServes: [ServeEvidence] { hasRepeatableEvidence ? reliableServes : serves }
    var medianReach: Double? { Self.median(measuredServes.map(\.reachHeight)) }
    var medianElbow: Double? { Self.median(measuredServes.compactMap(\.elbowAngle)) }
    var medianKnee: Double? { Self.median(measuredServes.compactMap(\.kneeAngle)) }
    var reachSpread: Double? {
        guard hasRepeatableEvidence else { return nil }
        let xs = reliableServes.map(\.reachHeight)
        let mean = xs.reduce(0, +) / Double(xs.count)
        return sqrt(xs.reduce(0) { $0 + pow($1 - mean, 2) } / Double(xs.count))
    }
    var qualityTitle: String {
        if serves.isEmpty { return "還沒有足夠的發球證據" }
        if !hasRepeatableEvidence { return "初步觀察・再錄幾球更完整" }
        return coverage >= 0.7 ? "已有可重複比對的證據" : "已有發球片段・部分畫面不清楚"
    }
    var limitations: [String] {
        var notes = ["以單機位 2D 骨架估計動作；推估觸球不是球與拍面接觸的偵測。", "尚未量測球速、落點或進球率；不推估 NTRP 等級。"]
        if !hasRepeatableEvidence { notes.append("至少需要 3 次證據較完整的發球；目前只列個別觀察，不判定固定問題或整體能力。") }
        if cameraAngle == .rear { notes.append("後方角度不適合量膝彎或手肘伸展，因此略過這兩項角度建議。") }
        if coverage < 0.7 { notes.append("全身或關鍵關節不清楚的畫面較多。請固定手機、讓手腳完整入鏡。") }
        if multiplePersonFrames > 0 { notes.append("偵測到多個人物候選的影格已略過，避免把其他人的關節當成你的動作。") }
        return notes
    }
    var tips: [CoachingTip] {
        coachingTips(for: measuredServes, requireMajority: hasRepeatableEvidence)
    }

    func individualTips(for serve: ServeEvidence) -> [CoachingTip] {
        coachingTips(for: [serve], requireMajority: false)
    }

    private func coachingTips(for evidence: [ServeEvidence], requireMajority: Bool) -> [CoachingTip] {
        var tips: [CoachingTip] = []
        let reach = evidence.filter { $0.reachHeight < 1.6 }
        let elbow = evidence.filter { ($0.elbowAngle ?? 180) < 155 }
        let knee = evidence.filter { ($0.kneeAngle ?? 0) > 155 }
        func sufficient(_ matching: [ServeEvidence]) -> Bool {
            !matching.isEmpty && (!requireMajority || matching.count * 2 > evidence.count)
        }
        let prefix = requireMajority ? "多數可讀發球中" : "這次片段中"
        if sufficient(reach) {
            tips.append(CoachingTip(id: "reach", title: "把揮拍方向帶向上方", observation: "\(prefix)，推估觸球時的手腕高度低於髖肩距離的 1.6 倍。", reason: "較低的伸展位置可能壓縮揮拍空間。請先回看畫面，確認推估時機是否正確。", cue: "向上伸展，輕鬆揮出", drill: "先做 2 組、每組 10 次拋球練習，再以六成力做 10 次發球；不要刻意鎖死手肘。", serveIDs: reach.map(\.id)))
        }
        if cameraAngle == .side && sufficient(elbow) {
            tips.append(CoachingTip(id: "extension", title: "讓持拍手臂有延伸空間", observation: "\(prefix)，推估觸球畫面的肩肘腕夾角小於 155°。", reason: "手肘較彎可能與拋球位置或時機有關。2D 角度受視角影響，請對照自己的骨架畫面。", cue: "拋穩，再向上延伸", drill: "不擊球拋接 20 次；接著做 2 組、每組 8 次低強度完整揮拍，讓動作自然延伸。", serveIDs: elbow.map(\.id)))
        }
        if cameraAngle == .side && sufficient(knee) {
            tips.append(CoachingTip(id: "loading", title: "先有蓄力，再向上揮", observation: "\(prefix)，獎盃姿勢附近的可見膝角大於 155°。", reason: "腿部蓄力可能較少；不是越蹲越好，先建立平順的上下節奏。", cue: "穩定蓄力，向上伸展", drill: "做 2 組、每組 8 次影子發球：獎盃姿勢停 1 秒，再自然向上伸展。", serveIDs: knee.map(\.id)))
        }
        return Array(tips.prefix(3))
    }
    var strength: String {
        if let reach = medianReach, reach >= 1.9 { return "可讀片段的手腕伸展高度中位數達 1.9 倍髖肩距離，可持續觀察這個向上伸展的動作。" }
        return "已保留完整的準備、獎盃姿勢與隨揮片段，先從自己的動作證據開始調整。"
    }
    static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let m = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[m - 1] + sorted[m]) / 2 : sorted[m]
    }
}

/// Conservative full-cycle heuristic. Thresholds are coaching hints, not a validated skill rating.
enum ServeDetector {
    static func detect(frames: [PoseFrame], hand: RacketHand, cameraAngle: CameraAngle) -> [ServeEvidence] {
        guard frames.count >= 8 else { return [] }
        let frames = frames.filter { $0.time.isFinite }.sorted { $0.time < $1.time }
        let reaches = frames.map { $0.reach(hand) }
        var events: [ServeEvidence] = []
        var lastFinish = -Double.infinity
        for i in 2..<(frames.count - 2) {
            let contact = frames[i]
            guard contact.time - lastFinish > 0.5,
                  let reach = reaches[i], reach >= 1.5,
                  let above = contact.wristAboveShoulder(hand), above >= 0.5 else { continue }
            let elbow = contact.elbow(hand)
            // A reach peak alone can be a static raised hand. Require a loaded trophy and a fast rise/fall.
            let local = frames.indices.filter { abs(frames[$0].time - contact.time) <= 0.13 }
            guard local.allSatisfy({ (reaches[$0] ?? -100) <= reach + 0.015 }) else { continue }
            let past = frames.indices.filter { frames[$0].time >= contact.time - 2 && frames[$0].time <= contact.time - 0.12 }
            guard let trophyIndex = past.last(where: {
                guard let toss = frames[$0].wristAboveShoulder(hand.other), toss > 0.5,
                      let bend = frames[$0].elbow(hand), (45...145).contains(bend),
                      let raised = frames[$0].wristAboveShoulder(hand), raised < above - 0.3 else { return false }
                return true
            }) else { continue }
            let trophy = frames[trophyIndex]
            guard let readyIndex = frames.indices.last(where: {
                let frame = frames[$0]
                guard frame.time >= trophy.time - 2, frame.time < trophy.time - 0.08,
                      (frame.wristAboveShoulder(hand.other) ?? 100) < 0.3 else { return false }
                if let wrist = frame.wristAboveShoulder(hand) { return wrist < 0.3 }
                // Racket and ball hands often overlap in preparation. A visible lowered elbow is enough
                // to identify preparation, but never supplies a missing wrist measurement.
                guard let elbow = frame.point(hand.joint("Elbow")), let shoulder = frame.point(hand.joint("Shoulder")),
                      let torso = frame.torso else { return false }
                return (elbow.y - shoulder.y) / torso < -0.1
            }) else { continue }
            let future = frames.indices.filter { frames[$0].time >= contact.time + 0.08 && frames[$0].time <= contact.time + 1.2 }
            guard let finishIndex = future.first(where: {
                guard let reachAfter = reaches[$0], let down = frames[$0].wristAboveShoulder(hand) else { return false }
                return reach - reachAfter > 0.6 && down < 0.4
            }) else { continue }
            // Reject the earlier trophy plateau when a higher reach follows before the arm comes down.
            guard (i...finishIndex).allSatisfy({ (reaches[$0] ?? -100) <= reach + 0.05 }) else { continue }
            // Brief missing samples remain missing, rather than zero-filled or interpolated.
            // Retained phases must be readable; cuts, multi-person frames and long gaps break the cycle.
            let cycle = Array(frames[readyIndex...finishIndex])
            let tracked = cycle.filter { $0.torso != nil && ($0.point(hand.joint("Wrist")) != nil || $0.point(hand.joint("Elbow")) != nil) }
            let swing = Array(frames[trophyIndex...finishIndex])
            let readable = swing.filter { $0.reach(hand) != nil }
            guard !cycle.contains(where: { $0.multiplePeople == true }),
                  Double(tracked.count) / Double(cycle.count) >= 0.7,
                  zip(tracked, tracked.dropFirst()).allSatisfy({ $1.time - $0.time > 0 && $1.time - $0.time <= 0.3 }),
                  Double(readable.count) / Double(swing.count) >= 0.4,
                  readable.filter({ $0.time <= contact.time }).count >= 3,
                  zip(readable, readable.dropFirst()).allSatisfy({ $1.time - $0.time > 0 && $1.time - $0.time <= 0.3 }),
                  zip(cycle, cycle.dropFirst()).allSatisfy({ $1.time - $0.time > 0 && $1.time - $0.time <= 0.2 }) else { continue }
            var fastestRise = 0.0
            var fastestFall = 0.0
            for (previous, next) in zip(readable, readable.dropFirst()) {
                let dt = next.time - previous.time
                guard dt > 0, let a = previous.reach(hand), let b = next.reach(hand) else { continue }
                if next.time <= contact.time { fastestRise = max(fastestRise, (b - a) / dt) }
                else { fastestFall = max(fastestFall, (a - b) / dt) }
            }
            guard fastestRise >= 1.5, fastestFall >= 1.5 else { continue }
            // Every reported measurement belongs to an actual retained evidence frame.
            let knees = [trophy.angle("leftHip", "leftKnee", "leftAnkle"), trophy.angle("rightHip", "rightKnee", "rightAnkle")].compactMap { $0 }
            let required = ["leftShoulder", "rightShoulder", "leftHip", "rightHip", hand.joint("Elbow"), hand.joint("Wrist")]
            var confidences = cycle.flatMap { frame in required.compactMap { frame.point($0)?.confidence } }
            confidences += [frames[readyIndex].point(hand.other.joint("Wrist"))?.confidence ?? 0,
                            trophy.point(hand.other.joint("Wrist"))?.confidence ?? 0]
            if cameraAngle == .side && !knees.isEmpty {
                confidences += ["leftHip", "leftKnee", "leftAnkle", "rightHip", "rightKnee", "rightAnkle"].compactMap { trophy.point($0)?.confidence }
            }
            let confidence = min(confidences.min() ?? 0, Double(readable.count) / Double(swing.count), Double(tracked.count) / Double(cycle.count))
            events.append(ServeEvidence(ready: frames[readyIndex], trophy: trophy, contact: contact, finish: frames[finishIndex],
                                        elbowAngle: cameraAngle == .side ? elbow : nil,
                                        kneeAngle: cameraAngle == .side ? knees.min() : nil,
                                        reachHeight: reach, confidence: confidence))
            lastFinish = frames[finishIndex].time
        }
        return events
    }
}
