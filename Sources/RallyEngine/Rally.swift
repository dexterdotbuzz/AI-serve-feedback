import Foundation

/// One stretch of play worth keeping: a rally, or in a lesson one basket-fed set.
struct Rally: Codable, Sendable, Equatable, Identifiable {
    /// Position in the video, counting from 1.
    var id: Int
    /// Where the clip starts and ends, in seconds. Includes a little room before the first and after the last hit.
    var start: Double
    var end: Double
    /// When the near player hit the ball.
    var shots: [Double]
    /// True when the evidence is thin and a person should take a look.
    var isUncertain: Bool

    var duration: Double { end - start }
}
