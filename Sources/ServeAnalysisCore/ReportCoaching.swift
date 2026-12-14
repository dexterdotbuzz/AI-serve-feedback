import CoreMedia
import Foundation

enum ServeStage: String, CaseIterable, Identifiable {
    case ready, trophy, reach, finish

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ready: return "準備"
        case .trophy: return "獎盃蓄力"
        case .reach: return "向上伸展"
        case .finish: return "隨揮"
        }
    }

    var frameIndex: Int {
        switch self {
        case .ready: return 0
        case .trophy: return 1
        case .reach: return 2
        case .finish: return 3
        }
    }

    var cue: String {
        switch self {
        case .ready: return "站穩，放鬆。"
        case .trophy: return "手向上，腿蓄力。"
        case .reach: return "拋穩，往上伸。"
        case .finish: return "揮到底，站穩。"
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
    var headline: String {
        if report.serves.isEmpty { return "這次先調整拍攝方式" }
        if focus == nil { return "先練穩發球節奏" }
        return focusStage == .trophy ? "先蓄力，再往上伸" : "讓持拍手向上有空間"
    }

    var drill: String {
        focus?.drill ?? "用舒服的速度做 2 組、每組 8 次空揮，讓蓄力、上揮和隨揮連成一個動作。"
    }

    var retakeGuidance: [String] {
        var steps = ["核對持拍手與鏡位。固定手機，讓手腳和球拍完整入鏡，連續錄幾次自然發球。"]
        if report.multiplePersonFrames > 0 {
            steps.append("有些影格同時辨識到多個人物候選。重拍時只讓發球者入鏡。")
        }
        return steps
    }

    var evidenceStatus: String { report.hasRepeatableEvidence ? "多球觀察" : "片段提示・待確認" }

    func shotIndices(for tip: CoachingTip) -> [Int] {
        report.serves.indices.filter { tip.serveIDs.contains(report.serves[$0].id) }
    }

    func tips(at index: Int) -> [CoachingTip] {
        guard report.serves.indices.contains(index) else { return [] }
        return report.individualTips(for: report.serves[index])
    }

    func evidence(for stage: ServeStage, at index: Int) -> (frame: PoseFrame, imageName: String?)? {
        guard report.serves.indices.contains(index) else { return nil }
        let frameIndex = stage.frameIndex
        let serve = report.serves[index]
        return (serve.phases[frameIndex], serve.imageNames.indices.contains(frameIndex) ? serve.imageNames[frameIndex] : nil)
    }
}

/// Exact boundaries from the retained points in the original movie timeline.
struct ServeReplaySegment {
    let start: CMTime
    let end: CMTime

    init?(serve: ServeEvidence) {
        let start = serve.ready.presentationTime
        let end = serve.finish.presentationTime
        guard start.isNumeric, end.isNumeric, start >= .zero, end > start else { return nil }
        self.start = start
        self.end = end
    }
}
