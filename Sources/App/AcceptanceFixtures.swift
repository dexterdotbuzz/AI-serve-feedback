#if DEBUG
import SwiftUI

/// Synthetic UI fixtures are opt-in in Debug and never included in an App Store build.
enum AcceptanceFixtures {
    /// Starts empty for UI tests. `--cut-fixture` adds the drawn clip that the test hands over, so the real detector has something to work on.
    @MainActor static func makeEditStore() -> EditStore {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--uitesting") else { return EditStore() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ServeScope-UITests-AutoCut")
        try? FileManager.default.removeItem(at: root)
        let store = EditStore(root: root)
        if args.contains("--cut-fixture"), let data = ProcessInfo.processInfo.environment["SERVESCOPE_UI_CLIP"].flatMap({ Data(base64Encoded: $0) }) {
            let clip = TemporaryVideos.file(type: "mp4")
            Task {
                do {
                    try data.write(to: clip)
                    _ = try await store.add(clip, assetID: nil)
                } catch { store.error = error.localizedDescription }
            }
        }
        return store
    }

    @MainActor static func makeStore() -> CoachStore {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--uitesting") else { return CoachStore() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ServeScope-UITests")
        try? FileManager.default.removeItem(at: root)
        let store = CoachStore(root: root)
        guard args.contains("--report-fixture") || args.contains("--empty-report-fixture") else { return store }
        let joints: [String: PosePoint] = [
            "rightShoulder": .init(x: 0.6, y: 0.6), "leftShoulder": .init(x: 0.42, y: 0.6),
            "rightHip": .init(x: 0.6, y: 0.38), "leftHip": .init(x: 0.42, y: 0.38),
            "rightElbow": .init(x: 0.64, y: 0.76), "rightWrist": .init(x: 0.68, y: 0.92),
            "leftElbow": .init(x: 0.35, y: 0.73), "leftWrist": .init(x: 0.35, y: 0.87),
            "rightKnee": .init(x: 0.66, y: 0.25), "leftKnee": .init(x: 0.48, y: 0.25),
            "rightAnkle": .init(x: 0.6, y: 0.08), "leftAnkle": .init(x: 0.42, y: 0.08)
        ]
        let frames = [0.2, 0.8, 1.2, 1.7].map { PoseFrame(time: $0, width: 800, height: 600, joints: joints) }
        var serve = ServeEvidence(ready: frames[0], trophy: frames[1], contact: frames[2], finish: frames[3], elbowAngle: 172, kneeAngle: 160, reachHeight: 2.1, confidence: 0.88)
        let later = frames.map { PoseFrame(time: $0.time + 3, width: $0.width, height: $0.height, joints: $0.joints) }
        var bent = ServeEvidence(ready: later[0], trophy: later[1], contact: later[2], finish: later[3],
                                 elbowAngle: 145, kneeAngle: 148, reachHeight: 1.8, confidence: 0.62)
        var report = SessionReport(hand: .left, cameraAngle: .side, duration: 12, analyzedFrames: 360, readableFrames: 320,
                                   multiplePersonFrames: 0, serves: [])
        let folder = store.folder(for: report)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<4 {
            let name = "fixture-\(i).jpg"
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: format).image { ctx in
                UIColor(red: 0.08, green: 0.18, blue: 0.14, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
                let text = "SYNTHETIC UI FIXTURE · NOT REAL ANALYSIS"
                text.draw(at: CGPoint(x: 24, y: 24), withAttributes: [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.white])
            }
            try? image.jpegData(compressionQuality: 0.9)?.write(to: folder.appendingPathComponent(name))
            serve.imageNames.append(name)
            bent.imageNames.append(name)
        }
        if !args.contains("--empty-report-fixture") { report.serves = [serve, bent] }
        if let data = ProcessInfo.processInfo.environment["SERVESCOPE_UI_REPLAY"].flatMap({ Data(base64Encoded: $0) }),
           (try? data.write(to: folder.appendingPathComponent("synthetic-replay.mp4"))) != nil {
            report.videoFileName = "synthetic-replay.mp4"
        }
        store.reports = [report]
        return store
    }
}
#endif
