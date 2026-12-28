import Foundation

/// How far a few pieces of work have come that are done at the same time.
///
/// Tells it once for each percent. There can be a hundred thousand pictures, and whoever shows the progress draws a page again each time.
final class SharedProgress: @unchecked Sendable {
    private let total: Double
    private let tell: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var done: [AnyHashable: Double] = [:]
    private var told = 0.0

    init(total: Double, tell: @escaping @Sendable (Double) -> Void) {
        self.total = max(total, 0.001)
        self.tell = tell
    }

    func reached(_ amount: Double, in piece: AnyHashable) { set(piece) { max($0, amount) } }

    /// What was done of this piece has to be done again.
    func startOver(_ piece: AnyHashable) { set(piece) { _ in 0 } }

    private func set(_ piece: AnyHashable, _ change: (Double) -> Double) {
        lock.withLock {
            done[piece] = change(done[piece] ?? 0)
            let fraction = min(1, done.values.reduce(0, +) / total)
            guard abs(fraction - told) >= 0.01 else { return }
            told = fraction
            tell(fraction)
        }
    }
}
