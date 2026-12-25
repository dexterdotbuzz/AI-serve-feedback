import AVFoundation
import Foundation

/// Compile with the production engine files. Lists every rally found in a video and can write the two edited videos.
@main struct FindRallies {
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        func folder(_ option: String) throws -> URL? {
            guard let index = args.firstIndex(of: option), args.indices.contains(index + 1) else { return nil }
            let url = URL(fileURLWithPath: args[index + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        guard let path = args.first, !path.hasPrefix("--") else {
            print("Usage: find-rallies VIDEO [--trace DIRECTORY] [--export DIRECTORY]")
            Foundation.exit(2)
        }

        let began = Date()
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let trace = try await MatchAnalyzer().trace(asset)
        let report = trace.report
        let elapsed = -began.timeIntervalSinceNow
        print("\(clock(report.duration)) of video, \(report.rallies.count) rallies; \(trace.summary); took \(String(format: "%.1f", elapsed)) s")
        for rally in report.rallies {
            print(String(format: "%3d  %7@ - %7@  %5.1f s  %2d shots%@", rally.id, clock(rally.start), clock(rally.end), rally.duration, rally.shots.count, rally.isUncertain ? "  ?" : ""))
        }
        let highlight = HighlightPicker.pick(from: report.rallies)
        print("all rallies \(clock(report.rallies.reduce(0) { $0 + $1.duration })), highlight \(highlight.map { "#\($0.rally)" }.joined(separator: " ")) = \(clock(highlight.reduce(0) { $0 + $1.duration }))")

        if let folder = try folder("--trace") {
            // The numbers behind the decision. The test fixtures are made from the last two.
            for (name, table) in [("cues", trace.cueTable), ("impacts", trace.impactTable), ("travel", trace.travelTable)] {
                try table.write(to: folder.appendingPathComponent("\(name).csv"), atomically: true, encoding: .utf8)
            }
        }
        if let folder = try folder("--export") {
            let editor = try await MontageEditor(asset: asset)
            for (name, clips) in [("all", report.rallies.map(\.clip)), ("highlight", highlight)] {
                let started = Date()
                let montage = try await editor.montage(of: clips)
                try await editor.write(montage, to: folder.appendingPathComponent("\(name).mov"))
                print("wrote \(name).mov, \(clock(montage.duration)), \(montage.isCopyable ? "copied" : "compressed") in \(String(format: "%.1f", -started.timeIntervalSinceNow)) s")
            }
        }
    }

    private static func clock(_ seconds: Double) -> String { String(format: "%d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60)) }
}
