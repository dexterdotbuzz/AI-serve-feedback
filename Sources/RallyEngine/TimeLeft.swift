import Foundation

/// How much longer something takes, judged by how fast it is going.
struct TimeLeft {
    /// Nil until it can be told.
    private(set) var seconds: Double?
    private var start: (time: Date, fraction: Double)?
    private var latest = 0.0

    /// Nothing was done for a while. That says nothing about the rest, so the clock starts again with the next step.
    mutating func restart() { start = nil }

    mutating func update(_ fraction: Double, at now: Date) {
        // Something has to be done again. How fast it goes shows from here on.
        if fraction < latest { restart() }
        latest = fraction
        // Getting ready takes its time as well, but only once.
        guard fraction > 0 else { return }
        guard let start else { return self.start = (now, fraction) }
        let done = fraction - start.fraction
        if done >= 0.03 { seconds = now.timeIntervalSince(start.time) * (1 - fraction) / done }
    }
}
