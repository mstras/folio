import Foundation

/// Snapshot the app writes into the shared App Group so widgets can render without network access.
struct WidgetSnapshot: Codable {
    var bookId: String?
    var title: String?
    var author: String?
    var percent: Double
    var chapter: String?
    var streak: Int
    var todayMinutes: Int
    var goalMinutes: Int
    var updated: Date

    static let appGroup = "group.com.strasserco.folio"
    static var containerURL: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) }
    static var coverURL: URL? { containerURL?.appendingPathComponent("widget-cover.jpg") }

    static func load() -> WidgetSnapshot? {
        guard let url = containerURL?.appendingPathComponent("widget.json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
    func save() {
        guard let url = Self.containerURL?.appendingPathComponent("widget.json"), let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
    static let placeholder = WidgetSnapshot(bookId: nil, title: "The Lighthouse Letter", author: "Wren Hallam", percent: 0.42, chapter: "Three Bells", streak: 6, todayMinutes: 14, goalMinutes: 20, updated: .now)
}
