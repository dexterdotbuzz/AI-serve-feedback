import Foundation

/// Compile with the production core files; outputs contain only real input evidence.
@main struct AnalyzeServeVideo {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 5, let hand = RacketHand(rawValue: args[3]), let angle = CameraAngle(rawValue: args[4]) else {
            print("Usage: analyze VIDEO OUTPUT_DIRECTORY right|left side|rear")
            Foundation.exit(2)
        }
        let folder = URL(fileURLWithPath: args[2], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report = try await VideoAnalyzer.analyze(url: URL(fileURLWithPath: args[1]), folder: folder, hand: hand, angle: angle) { _ in }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: folder.appendingPathComponent("report.json"), options: .atomic)
        print("frames=\(report.analyzedFrames) readable=\(report.readableFrames) multiple=\(report.multiplePersonFrames) serves=\(report.serves.count)")
        for serve in report.serves {
            print("phases=\(serve.phases.map { String(format: "%.3f", $0.time) }.joined(separator: ",")) reach=\(String(format: "%.2f", serve.reachHeight))")
        }
    }
}
