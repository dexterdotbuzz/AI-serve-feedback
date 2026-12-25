import AVFoundation
import Testing
@testable import RallyEngine

struct InterruptionTests {
    private final class Counter: @unchecked Sendable {
        var interruptions = 0
        var tries = 0
    }

    private func analyzer(watching counter: Counter) -> MatchAnalyzer {
        var analyzer = MatchAnalyzer()
        analyzer.interruptions = { counter.interruptions }
        return analyzer
    }

    @Test func workDoneAcrossAnInterruptionIsRepeated() async throws {
        let counter = Counter()
        let result = try await analyzer(watching: counter).persistently {
            counter.tries += 1
            if counter.tries <= 5 { counter.interruptions += 1 }
            return counter.tries
        }
        #expect(result == 6)
    }

    @Test func failuresCausedByAnInterruptionDoNotCount() async throws {
        let counter = Counter()
        let result = try await analyzer(watching: counter).persistently {
            counter.tries += 1
            if counter.tries <= 5 { counter.interruptions += 1; throw MatchError.unreadable }
            return counter.tries
        }
        #expect(result == 6)
    }

    @Test func damagedPartsAreGivenUpAfterThreeTries() async throws {
        let counter = Counter()
        let result: Int? = try await analyzer(watching: counter).persistently {
            counter.tries += 1
            throw MatchError.unreadable
        }
        #expect(result == nil)
        #expect(counter.tries == 3)
    }

    @Test func cancellingStopsAtOnce() async throws {
        let counter = Counter()
        await #expect(throws: CancellationError.self) {
            try await analyzer(watching: counter).persistently { () -> Int in
                counter.tries += 1
                throw CancellationError()
            }
        }
        #expect(counter.tries == 1)
    }

    @Test func aCancelledAnalysisDoesNotEvenOpenTheVideo() async {
        let missing = AVURLAsset(url: URL(fileURLWithPath: "/missing.mov"))
        let task = Task.detached {
            // Only begin once it is cancelled, whatever the scheduler does.
            while !Task.isCancelled { await Task.yield() }
            return try await MatchAnalyzer().analyze(missing)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
