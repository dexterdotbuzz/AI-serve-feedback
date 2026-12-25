import AVFoundation
import XCTest
@testable import RallyEngine
@testable import ServeAnalysisCore

/// There are only as many Swift threads as cores, and the system's media code needs one of them to deliver a picture.
/// These are XCTests because nothing else runs beside those.
final class FewThreadsTests: XCTestCase {
    private var movie: NumberedMovie!
    private var folder: URL!

    override func setUp() async throws {
        movie = try await NumberedMovie(seconds: 4, keyframeEvery: 32, lead: .zero)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: movie.url)
        try? FileManager.default.removeItem(at: folder)
    }

    func testAServeAnalysisLeavesTheLastThreadToTheSystem() async throws {
        let short = try await NumberedMovie(seconds: 1, keyframeEvery: 32)
        defer { try? FileManager.default.removeItem(at: short.url) }
        try await check(leaving: 1) { [folder] in
            let report = try await VideoAnalyzer.analyze(url: short.url, folder: folder!, hand: .right, angle: .side) { _ in }
            XCTAssertGreaterThan(report.analyzedFrames, 20)
        }
    }

    /// After the last picture the reader is closed while it is still at work, and that waits for the system, too. Not every time, so this is done often.
    func testEvidencePicturesLeaveTheLastThreadToTheSystem() async throws {
        try await check(leaving: 1) { [self] in for _ in 0..<20 { try await writeEvidence() } }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 4)
    }

    /// Waiting for a picture elsewhere must not hide that the analysis was cancelled.
    func testEvidencePicturesStopWhenTheAnalysisIsCancelled() async throws {
        let analysis = Task.detached { [self] in
            while !Task.isCancelled { await Task.yield() }
            try await writeEvidence()
        }
        analysis.cancel()
        let result = await analysis.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testAServeAnalysisStopsWhenItIsCancelled() async throws {
        let url = movie.url, folder = folder!
        nonisolated(unsafe) var reports = 0
        let result = await Task.detached {
            try await VideoAnalyzer.analyze(url: url, folder: folder, hand: .right, angle: .side) { _ in
                reports += 1
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(reports, 1, "It went on after it was cancelled")
    }

    private func writeEvidence() async throws {
        let asset = AVURLAsset(url: movie.url)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        func frame(_ number: Int) -> PoseFrame { PoseFrame(time: Double(number) / 30, width: 384, height: 216, joints: [:]) }
        var serves = [ServeEvidence(ready: frame(3), trophy: frame(30), contact: frame(31), finish: frame(60), elbowAngle: nil, kneeAngle: nil, reachHeight: 0, confidence: 1)]
        try await VideoAnalyzer.writeEvidence(asset: asset, track: track, composition: AVMutableVideoComposition(propertiesOf: asset), serves: &serves, folder: folder)
    }

    /// Reading pictures keeps one thread waiting. Reading sound at the same time must not take a second one.
    func testSavingNeedsOnlyOneThreadBesideTheSystem() async throws {
        let editor = try await MontageEditor(asset: AVURLAsset(url: movie.url))
        let montage = try await editor.montage(of: [Clip(rally: 1, start: 0, end: 4)])
        try await check(leaving: 2) { [folder] in try await editor.write(montage, to: folder!.appendingPathComponent("saved.mov")) }
    }

    private func check(leaving free: Int, _ work: @escaping () async throws -> Void) async throws {
        let others = BusyThreads(leaving: free)
        let result = await Task.detached(priority: .userInitiated) { try await work() }.result
        XCTAssertTrue(others.stop(), "It went on only once the other threads were free again")
        try result.get()
    }
}

/// Keeps all but a few of Swift's threads busy, like a device with few cores that does something else as well.
/// They are free again after a minute, so that a test which needs one more fails instead of never ending.
private final class BusyThreads: @unchecked Sendable {
    private let count: Int, end = DispatchTime.now() + 60
    private let started = DispatchSemaphore(value: 0), over = DispatchSemaphore(value: 0)

    init(leaving free: Int) {
        count = max(0, ProcessInfo.processInfo.activeProcessorCount - free)
        for _ in 0..<count { Task.detached(priority: .userInitiated) { self.keepBusy() } }
        for _ in 0..<count { _ = started.wait(timeout: end) }
    }

    private func keepBusy() {
        started.signal()
        _ = over.wait(timeout: end)
    }

    /// Whether they were busy all the time.
    func stop() -> Bool {
        let wereBusy = DispatchTime.now() < end
        for _ in 0..<count { over.signal() }
        return wereBusy
    }
}
