import Foundation

struct AuthInfo: Codable { let required: Bool; let ok: Bool }
struct TokenResponse: Codable { let token: String }
struct OK: Codable { let ok: Bool? }

struct Shortcut: Codable, Hashable { let title: String; let href: String }

struct Source: Codable, Identifiable, Hashable {
    let id: Int
    var name: String
    var type: String
    var url: String
    var username: String?
    var hasPassword: Bool?
    var recentUrl: String?
    var color: String?
    var shortcuts: [Shortcut]?
    var error: String?
    var typeLabel: String { ["calibre-web": "Calibre-Web", "calibre": "Calibre", "komga": "Komga", "kavita": "Kavita", "audiobookshelf": "Audiobookshelf"][type] ?? "OPDS catalog" }
}

struct Acquisition: Codable, Hashable { let href: String; let type: String?; let format: String? }

struct Entry: Codable, Identifiable, Hashable {
    let id: String
    let kind: String
    let title: String
    var authors: [String]?
    var summary: String?
    var updated: String?
    var cover: String?
    var thumb: String?
    var href: String?
    var acquisitions: [Acquisition]?
    var format: String?
    var categories: [String]?
    var series: String?
    var seriesIndex: String?
    var sourceId: Int?
    var bookId: String?
    var coverUrl: String?
    var thumbUrl: String?
    var percent: Double?
    var finished: Bool?
    var opened: Bool?
    var sourceName: String?
    var absId: String?

    var isBook: Bool { kind == "book" }
    var authorLine: String { (authors ?? []).joined(separator: ", ") }
    var imagePath: String? { [thumbUrl, coverUrl].compactMap { $0 }.first { !$0.isEmpty } }
    var isNew: Bool {
        guard opened != true else { return false }
        let ms = parseDateMs(updated)
        return ms > 0 && Date().timeIntervalSince1970 * 1000 - ms < 14 * 86400 * 1000
    }
    var readable: Bool { ["epub", "pdf", "audio", "cbz", "cbr"].contains(format ?? "") }
}

struct FeedLinks: Codable, Hashable {
    var next: String?
    var prev: String?
    var start: String?
    var search: String?
    var nextURL: String? { (next?.isEmpty ?? true) ? nil : next }
}
struct FeedGroup: Codable, Hashable { let title: String; let href: String?; let entries: [Entry] }
struct Feed: Codable {
    var title: String?
    var entries: [Entry]
    var groups: [FeedGroup]?
    var links: FeedLinks
    var url: String?
}
struct RecentError: Codable, Hashable { let source: String?; let error: String }
struct RecentResponse: Codable { let items: [Entry]; let errors: [RecentError]? }
struct SearchResult: Codable, Identifiable { let source: Source; let entries: [Entry]; let error: String?; var id: Int { source.id } }
struct SearchResponse: Codable { let results: [SearchResult] }

struct Progress: Codable, Hashable {
    var locator: String
    var percent: Double
    var chapterIndex: Int
    var chapterTitle: String
    var chapterFraction: Double
    var updatedAt: Double
}

struct Book: Codable, Identifiable, Hashable {
    let id: String
    var sourceId: Int?
    var title: String
    var authors: String
    var series: String?
    var summary: String?
    var format: String
    var coverUrl: String
    var downloaded: Bool?
    var progress: Progress
    var recapOffer: Bool
    var recapMode: String
    var finishedAt: Double?
    var lastOpened: Double?
    var archived: Bool?
    var source: String?
    var isComic: Bool { format == "cbz" || format == "cbr" }
    var fromAudiobookshelf: Bool { source == "audiobookshelf" }
}

struct DayMinutes: Codable, Hashable, Identifiable { let day: String; let minutes: Int; var id: String { day } }
struct FinishedBook: Codable, Hashable, Identifiable { let id: String; let title: String; let authors: String; let finished_at: Double }
struct MonthBook: Codable, Hashable, Identifiable { let id: String; let title: String; let authors: String; let minutes: Int }
struct Achievement: Codable, Hashable, Identifiable { let id: String; let title: String; let desc: String; let earned: Bool }
struct Stats: Codable {
    struct Today: Codable { let day: String; let minutes: Int; let goal: Int }
    struct Streak: Codable { let current: Int; let longest: Int }
    struct Year: Codable { let minutes: Int; let finished: [FinishedBook]; let goal: Int }
    struct Month: Codable { let minutes: Int; let books: [MonthBook]; let activeDays: Int }
    let today: Today
    let streak: Streak
    let week: [DayMinutes]
    let days: [DayMinutes]
    let year: Year
    let month: Month
    let totalMinutes: Int
    let percentPerHour: Double?
    let achievements: [Achievement]
}

struct RecapJob: Codable { let status: String; let done: Int?; let total: Int?; let stage: String?; let result: String?; let error: String? }
struct JobRef: Codable { let jobId: String }

struct Annotation: Codable, Identifiable, Hashable {
    let id: String
    let kind: String
    let locator: String
    let text: String
    let note: String?
    let color: String?
    let chapter_title: String?
    let created_at: Double
}

struct ServerSettings: Codable {
    var dailyGoalMinutes: Int
    var yearlyGoalBooks: Int
    var recapMode: String
    var recapMinBreakHours: Double
    var aiReady: Bool?
    var recapMinPercent: Double?
    var ai: AISettings?
}

/// AI provider settings. Keys come back masked ("••••••") when set; send the mask back to keep them.
struct AISettings: Codable, Hashable {
    var provider: String = ""
    var geminiKey: String = ""
    var geminiModel: String = "gemini-3.5-flash-lite"
    var ollamaUrl: String = ""
    var ollamaModel: String = "llama3.1:8b"
    var openaiBase: String = "https://api.openai.com/v1"
    var openaiKey: String = ""
    var openaiModel: String = "gpt-4o-mini"

    init(provider: String = "", geminiKey: String = "", geminiModel: String = "gemini-3.5-flash-lite", ollamaUrl: String = "", ollamaModel: String = "llama3.1:8b",
         openaiBase: String = "https://api.openai.com/v1", openaiKey: String = "", openaiModel: String = "gpt-4o-mini") {
        self.provider = provider; self.geminiKey = geminiKey; self.geminiModel = geminiModel; self.ollamaUrl = ollamaUrl; self.ollamaModel = ollamaModel
        self.openaiBase = openaiBase; self.openaiKey = openaiKey; self.openaiModel = openaiModel
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys, _ d: String) -> String { ((try? c.decodeIfPresent(String.self, forKey: k)) ?? nil) ?? d }
        self.init(provider: s(.provider, ""), geminiKey: s(.geminiKey, ""), geminiModel: s(.geminiModel, "gemini-3.5-flash-lite"), ollamaUrl: s(.ollamaUrl, ""),
                  ollamaModel: s(.ollamaModel, "llama3.1:8b"), openaiBase: s(.openaiBase, "https://api.openai.com/v1"), openaiKey: s(.openaiKey, ""), openaiModel: s(.openaiModel, "gpt-4o-mini"))
    }
}

struct Track: Codable, Hashable { let index: Int; let duration: Double; let startOffset: Double; let url: String }
struct TracksResponse: Codable { let tracks: [Track] }
struct ComicPage: Codable, Hashable, Identifiable { let index: Int; let name: String; let url: String; var id: Int { index } }
struct PagesResponse: Codable { let count: Int; let pages: [ComicPage] }
struct BookCharacter: Codable, Hashable, Identifiable { let name: String; let aka: String; let role: String; let description: String; let fromEarlierBook: Bool; var id: String { name } }
struct Definition: Codable { struct Meaning: Codable, Hashable { let partOfSpeech: String; let definitions: [String] }; let word: String; let source: String; let phonetic: String; let meanings: [Meaning] }

/// Full server export payload returned by `GET /api/export` for moving from a Folio server to on-device mode.
struct ServerExport: Decodable {
    struct ExportSource: Decodable {
        let id: Int; let name: String; let type: String; let url: String
        let username: String?; let password: String?; let recentUrl: String?; let color: String?; let sort: Int?
    }
    struct ExportBook: Decodable {
        let id: String; let sourceId: Int?; let title: String; let authors: String?
        let series: String?; let seriesIndex: String?; let summary: String?; let cover: String?
        let acqHref: String; let acqType: String?; let format: String?; let absId: String?
        let addedAt: Double?; let lastOpened: Double?; let finishedAt: Double?; let archivedAt: Double?
        let locator: String?; let percent: Double?; let chapterIndex: Int?; let chapterTitle: String?; let chapterFraction: Double?; let progressAt: Double?
    }
    struct ExportSession: Decodable {
        let id: String; let bookId: String; let day: String; let startedAt: Double?
        let seconds: Int?; let pages: Int?; let percentStart: Double?; let percentEnd: Double?; let mode: String?
    }
    struct ExportAnnotation: Decodable {
        let id: String; let bookId: String; let kind: String; let locator: String
        let text: String?; let note: String?; let color: String?; let chapterTitle: String?; let createdAt: Double?
    }
    let sources: [ExportSource]
    let books: [ExportBook]
    let sessions: [ExportSession]
    let annotations: [ExportAnnotation]
    let settings: ServerSettings?
}
