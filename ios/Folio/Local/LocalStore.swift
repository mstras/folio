import Foundation

// On-device data for standalone mode. Every record carries `updatedAt` (epoch ms), and deletions are
// kept as tombstones, so the copies on different devices can be merged in any order with the same
// result (last writer wins per record). That is what makes iCloud sync conflict-free.

struct LSource: Codable, Hashable {
    var id: Int
    var name: String
    var type: String
    var url: String
    var username: String = ""
    var recentUrl: String = ""
    var color: String = ""
    var sort: Int = 0
    var updatedAt: Double
    var deleted: Bool = false
}

struct LBook: Codable, Hashable {
    var id: String
    var sourceId: Int
    var title: String
    var authors: String = ""
    var series: String = ""
    var seriesIndex: String = ""
    var summary: String = ""
    var cover: String = ""
    var acqHref: String
    var acqType: String = ""
    var format: String
    var absId: String = ""
    var addedAt: Double
    var lastOpened: Double = 0
    var finishedAt: Double = 0
    var archivedAt: Double = 0
    var updatedAt: Double
    var deleted: Bool = false
}

struct LProgress: Codable, Hashable {
    var locator: String = ""
    var percent: Double = 0
    var chapterIndex: Int = 0
    var chapterTitle: String = ""
    var chapterFraction: Double = 0
    var updatedAt: Double = 0
}

struct LSession: Codable, Hashable {
    var id: String
    var bookId: String
    var day: String
    var startedAt: Double
    var seconds: Int
    var pages: Int
    var percentStart: Double
    var percentEnd: Double
    var mode: String
    var updatedAt: Double
}

struct LAnnotation: Codable, Hashable {
    var id: String
    var bookId: String
    var kind: String
    var locator: String
    var text: String
    var note: String
    var color: String
    var chapterTitle: String
    var createdAt: Double
    var updatedAt: Double
    var deleted: Bool = false
}

/// AI provider settings. API keys are not stored here; they live in the (iCloud) Keychain.
struct LAIConfig: Codable, Hashable {
    var provider: String = ""
    var geminiModel: String = "gemini-3.5-flash-lite"
    var ollamaUrl: String = ""
    var ollamaModel: String = "llama3.1:8b"
    var openaiBase: String = "https://api.openai.com/v1"
    var openaiModel: String = "gpt-4o-mini"
}

struct LSettings: Codable, Hashable {
    var dailyGoalMinutes: Int = 20
    var yearlyGoalBooks: Int = 24
    var recapMode: String = "ask"
    var recapMinBreakHours: Double = 0
    var recapMinPercent: Double = 2
    var ai = LAIConfig()
    var updatedAt: Double = 0
}

struct LState: Codable {
    var version = 1
    var sources: [String: LSource] = [:]
    var books: [String: LBook] = [:]
    var progress: [String: LProgress] = [:]
    var sessions: [String: LSession] = [:]
    var annotations: [String: LAnnotation] = [:]
    var settings = LSettings()

    /// Merge another device's copy into this one. Returns true when anything changed.
    @discardableResult
    mutating func merge(_ o: LState) -> Bool {
        var changed = false
        func lww<T: Equatable>(_ mine: inout [String: T], _ theirs: [String: T], _ ts: (T) -> Double) {
            for (k, v) in theirs {
                if let m = mine[k] { if ts(v) > ts(m) { mine[k] = v; changed = true } }
                else { mine[k] = v; changed = true }
            }
        }
        lww(&sources, o.sources, \.updatedAt)
        lww(&books, o.books, \.updatedAt)
        lww(&progress, o.progress, \.updatedAt)
        lww(&sessions, o.sessions, \.updatedAt)
        lww(&annotations, o.annotations, \.updatedAt)
        if o.settings.updatedAt > settings.updatedAt { settings = o.settings; changed = true }
        return changed
    }
}

/// Persistence for `LState` plus the device-local recap cache. Not thread-safe on its own: owned by `LocalBackend` (an actor).
final class LocalStore {
    private(set) var state: LState
    private var recapCache: [String: String]
    let dir: URL

    init(directory: URL? = nil) {
        let d = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Local", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dir = d
        state = (try? JSONDecoder().decode(LState.self, from: Data(contentsOf: d.appendingPathComponent("state.json")))) ?? LState()
        recapCache = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: d.appendingPathComponent("recap-cache.json")))) ?? [:]
    }

    func mutate(_ f: (inout LState) -> Void) { f(&state); save() }
    func replace(_ s: LState) { state = s; save() }

    func save() {
        let enc = JSONEncoder()
        if let d = try? enc.encode(state) { try? d.write(to: dir.appendingPathComponent("state.json"), options: .atomic) }
    }

    func cached(_ key: String) -> String? { recapCache[key] }
    func cache(_ key: String, _ value: String) {
        recapCache[key] = value
        if recapCache.count > 2000 { recapCache.removeAll() } // crude cap; cache entries are cheap to rebuild
        if let d = try? JSONEncoder().encode(recapCache) { try? d.write(to: dir.appendingPathComponent("recap-cache.json"), options: .atomic) }
    }

    // Convenience lookups (tombstones hidden)
    var liveSources: [LSource] { state.sources.values.filter { !$0.deleted }.sorted { ($0.sort, $0.id) < ($1.sort, $1.id) } }
    func source(_ id: Int) -> LSource? { state.sources[String(id)].flatMap { $0.deleted ? nil : $0 } }
    func book(_ id: String) -> LBook? { state.books[id].flatMap { $0.deleted ? nil : $0 } }
}

/// Secrets for standalone mode. Stored as synchronizable Keychain items, so they follow the user
/// through iCloud Keychain when it's on, and stay on this device when it's off.
enum SecretStore {
    static func sourceKey(_ id: Int) -> String { "folio.source.\(id)" }
    static let geminiKey = "folio.ai.gemini"
    static let openaiKey = "folio.ai.openai"

    static func get(_ key: String) -> String { Keychain.get(key, synchronizable: true) ?? "" }
    static func set(_ key: String, _ value: String) {
        if value.isEmpty { Keychain.delete(key, synchronizable: true) } else { Keychain.set(value, for: key, synchronizable: true) }
    }
}
