import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity shown on the Lock Screen and in the Dynamic Island while reading or listening.
struct ReadingActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var percent: Double
        var detail: String        // chapter, or time left for audio
        var minutesToday: Int
        var goalMinutes: Int
        var playing: Bool
    }
    var bookId: String
    var title: String
    var author: String
    var isAudio: Bool
}
#endif
