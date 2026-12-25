import AVFoundation
import SwiftUI

/// Finds the rallies in one video and reports how far along it is.
@MainActor
final class CutJob: ObservableObject {
    enum Phase: Equatable {
        case waiting
        case listening
        case watching
    }

    @Published private(set) var phase = Phase.waiting
    /// 0…1 across everything that has to happen.
    @Published private(set) var fraction = 0.0
    @Published private(set) var secondsLeft: Double?
    /// When something that could be a hit was heard.
    @Published private(set) var sounds: [Double] = []
    /// Why the last attempt did not finish.
    @Published var problem: String?

    private var task: Task<Void, Never>?
    private var started: (at: Date, fraction: Double)?
    private var seenInterruptions = 0

    var isRunning: Bool { phase != .waiting }

    func start(_ edit: Edit, in store: EditStore) {
        guard !isRunning else { return }
        phase = .listening
        fraction = 0
        secondsLeft = nil
        sounds = []
        started = nil
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            defer {
                phase = .waiting
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let (report, pace) = try await analyze(store.video(of: edit))
                store.update(edit.id) {
                    $0.report = report
                    $0.pace = pace ?? $0.pace
                    $0.removed = []
                    $0.savedRallies = nil
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                if !Task.isCancelled { problem = Self.explain(error) }
            }
        }
    }

    func cancel() { task?.cancel() }

    private func analyze(_ video: URL) async throws -> (report: MatchReport, pace: Double?) {
        let gate = ForegroundGate()
        let began = Date()
        var analyzer = MatchAnalyzer()
        analyzer.interruptions = { await gate.pass() }
        let report = try await analyzer.analyze(AVURLAsset(url: video)) { progress in
            Task { @MainActor in self.show(progress, interruptions: gate.interruptions) }
        }
        let isTypical = gate.interruptions == 0 && report.duration > 60
        return (report, isTypical ? -began.timeIntervalSinceNow / report.duration : nil)
    }

    private func show(_ progress: MatchAnalyzer.Progress, interruptions: Int) {
        guard isRunning else { return }
        let phase = progress.stage == .listening ? Phase.listening : .watching
        // Listening is quick; give it the first tenth.
        let fraction = progress.stage == .listening ? progress.fraction * 0.1 : 0.1 + progress.fraction * 0.9
        if self.phase != phase || seenInterruptions != interruptions || started == nil {
            self.phase = phase
            seenInterruptions = interruptions
            started = (Date(), fraction)
            secondsLeft = nil
        }
        self.fraction = fraction
        sounds = progress.sounds
        if phase == .watching, let started, fraction - started.fraction > 0.04 {
            secondsLeft = -started.at.timeIntervalSinceNow * (1 - fraction) / (fraction - started.fraction)
        }
    }

    private static func explain(_ error: Error) -> String {
        switch error {
        case MatchError.noSound: return "這支影片沒有聲音，沒辦法找擊球。"
        case MatchError.noVideo, MatchError.unreadable: return "這支影片讀不出來。請先在「照片」確認能不能播放。"
        default: return error.localizedDescription
        }
    }
}

/// iOS forbids graphics work while the app is in the background. This holds the analysis there and counts how often that happened.
@MainActor
final class ForegroundGate {
    private(set) var interruptions = 0
    private var isAway = UIApplication.shared.applicationState == .background
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var observers: [NSObjectProtocol] = []

    init() {
        observe(UIApplication.didEnterBackgroundNotification) {
            $0.interruptions += 1
            $0.isAway = true
        }
        observe(UIApplication.didBecomeActiveNotification) {
            $0.isAway = false
            $0.waiting.forEach { $0.resume() }
            $0.waiting = []
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Returns at once in the foreground, otherwise when the app is back.
    func pass() async -> Int {
        while isAway { await withCheckedContinuation { waiting.append($0) } }
        return interruptions
    }

    private func observe(_ name: Notification.Name, _ change: @escaping @MainActor (ForegroundGate) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { change(self) } }
        })
    }
}
