import Foundation
import ActivityKit

/// Starts, updates and ends the reading Live Activity. Updates are throttled; ActivityKit also rate-limits.
@MainActor final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var activity: Activity<ReadingActivityAttributes>?
    private var lastUpdate = Date.distantPast
    private var state: ReadingActivityAttributes.ContentState?

    var enabled: Bool { UserDefaults.standard.object(forKey: "liveActivities") as? Bool ?? true }

    func start(book: Book, percent: Double, detail: String, minutesToday: Int, goal: Int, playing: Bool = false) {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end()
        let attrs = ReadingActivityAttributes(bookId: book.id, title: book.title, author: book.authors, isAudio: book.format == "audio")
        let s = ReadingActivityAttributes.ContentState(percent: percent, detail: detail, minutesToday: minutesToday, goalMinutes: goal, playing: playing)
        state = s
        activity = try? Activity.request(attributes: attrs, content: .init(state: s, staleDate: Date().addingTimeInterval(3600)))
    }

    func update(percent: Double? = nil, detail: String? = nil, minutesToday: Int? = nil, playing: Bool? = nil, force: Bool = false) {
        guard let activity, var s = state else { return }
        if let percent { s.percent = percent }; if let detail { s.detail = detail }
        if let minutesToday { s.minutesToday = minutesToday }; if let playing { s.playing = playing }
        guard s != state else { return }
        state = s
        guard force || Date().timeIntervalSince(lastUpdate) > 20 else { return }
        lastUpdate = Date()
        Task { await activity.update(.init(state: s, staleDate: Date().addingTimeInterval(3600))) }
    }

    func end() {
        let current = activity
        activity = nil; state = nil
        let all = Activity<ReadingActivityAttributes>.activities
        Task {
            if let current { await current.end(nil, dismissalPolicy: .immediate) }
            for a in all where a.id != current?.id { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Removes stale Live Activities left behind if the app was terminated while reading.
    func cleanupOrphans() {
        guard activity == nil else { return }
        let stale = Activity<ReadingActivityAttributes>.activities
        guard !stale.isEmpty else { return }
        Task { for a in stale { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}
