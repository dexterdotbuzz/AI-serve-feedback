import Foundation

enum ServeStage: String, CaseIterable, Identifiable {
    case ready, toss, trophy, drive, reach, finish

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ready: return "準備"
        case .toss: return "拋球"
        case .trophy: return "獎盃蓄力"
        case .drive: return "拍頭下沉與蹬伸"
        case .reach: return "向上伸展"
        case .finish: return "隨揮"
        }
    }

    var frameIndex: Int? {
        switch self {
        case .ready: return 0
        case .trophy: return 1
        case .reach: return 2
        case .finish: return 3
        case .toss, .drive: return nil
        }
    }

    var cue: String {
        switch self {
        case .ready: return "站穩，放鬆。"
        case .toss: return "把球平順送上去。"
        case .trophy: return "手向上，腿蓄力。"
        case .drive: return "腿帶動，拍往上。"
        case .reach: return "拋穩，往上伸。"
        case .finish: return "揮到底，站穩。"
        }
    }

    func instruction(for hand: RacketHand) -> String {
        switch self {
        case .ready: return "\(hand.title)持拍、\(hand.other.title)持球。身體側向球網，站穩並放鬆肩膀，再開始拋球。"
        case .toss: return "用\(hand.other.title)把球送到持拍手能舒服向上伸的位置。拋偏就讓球落下，重新開始。"
        case .trophy: return "拋球手向上引導，持拍側手肘自然抬到肩附近。膝蓋微彎，準備往上伸。"
        case .drive: return "腿和身體向上伸展時，讓拍頭順勢落向身後再揮上去。保持肩膀和手腕放鬆。"
        case .reach: return "向上揮拍時，讓\(hand.title)和球拍舒服地朝斜上方延伸，手肘保持自然，避免鎖死。"
        case .finish: return "讓球拍順勢收向身體另一側。落地後站穩，準備下一拍。"
        }
    }
}

extension CoachingTip {
    var stage: ServeStage { id == "loading" ? .trophy : .reach }

    var visualObservation: String {
        switch id {
        case "loading": return "蓄力畫面裡，膝蓋看起來彎得較少。"
        case "extension": return "向上伸展的畫面裡，持拍手肘看起來仍偏彎。"
        default: return "向上伸展的畫面裡，持拍手看起來還有往上伸的空間。"
        }
    }
}

struct ReportCoaching {
    let report: SessionReport

    var focus: CoachingTip? { report.tips.first }
    var focusStage: ServeStage { focus?.stage ?? .reach }
    var focusIndex: Int? {
        if let focus { return shotIndices(for: focus).first }
        return report.serves.indices.max { report.serves[$0].confidence < report.serves[$1].confidence }
    }

    var headline: String {
        if report.serves.isEmpty { return "這次先調整拍攝方式" }
        if focus == nil { return "先練穩發球節奏" }
        return focusStage == .trophy ? "先蓄力，再往上伸" : "讓持拍手向上有空間"
    }

    var cue: String { focus == nil ? "站穩，平順揮拍。" : focusStage.cue }

    var drill: String {
        focus?.drill ?? "用舒服的速度做 2 組、每組 8 次空揮，讓蓄力、上揮和隨揮連成一個動作。"
    }

    var retest: String {
        let check = focusStage == .trophy ? "觀察腿部蓄力到向上伸展是否連貫。" : "觀察持拍手是否能舒服地向上延伸，揮拍是否順暢。"
        return "沿用這次的持拍手和鏡位，以相近距離錄 8–10 球，讓全身與球拍入鏡。\(check)"
    }

    var evidenceStatus: String { report.hasRepeatableEvidence ? "多球觀察" : "片段提示・待確認" }

    func shotIndices(for tip: CoachingTip) -> [Int] {
        report.serves.indices.filter { tip.serveIDs.contains(report.serves[$0].id) }
    }

    func tips(for stage: ServeStage, at index: Int) -> [CoachingTip] {
        guard report.serves.indices.contains(index) else { return [] }
        return report.tips.filter { $0.stage == stage && $0.serveIDs.contains(report.serves[index].id) }
    }

    func evidence(for stage: ServeStage, at index: Int) -> (frame: PoseFrame, imageName: String?)? {
        guard report.serves.indices.contains(index), let frameIndex = stage.frameIndex else { return nil }
        let serve = report.serves[index]
        return (serve.phases[frameIndex], serve.imageNames.indices.contains(frameIndex) ? serve.imageNames[frameIndex] : nil)
    }
}
