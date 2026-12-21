import WidgetKit
import SwiftUI

private let accent = Brand.main

struct Entry: TimelineEntry { let date: Date; let snap: WidgetSnapshot; let cover: UIImage? }

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snap: .placeholder, cover: nil) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(current(context.isPreview)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // Refresh at midnight so "today" resets; the app also reloads widgets whenever it syncs.
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)) ?? .now.addingTimeInterval(86400)
        completion(Timeline(entries: [current(false)], policy: .after(midnight)))
    }
    private func current(_ preview: Bool) -> Entry {
        var snap = WidgetSnapshot.load() ?? (preview ? .placeholder : WidgetSnapshot(bookId: nil, title: nil, author: nil, percent: 0, chapter: nil, streak: 0, todayMinutes: 0, goalMinutes: 20, updated: .now))
        if !Calendar.current.isDateInToday(snap.updated) { snap.todayMinutes = 0 }
        let cover = WidgetSnapshot.coverURL.flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:))
        return Entry(date: .now, snap: snap, cover: cover)
    }
}

struct StreakView: View {
    let e: Entry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let p = min(1, Double(e.snap.todayMinutes) / Double(max(1, e.snap.goalMinutes)))
        switch family {
        case .accessoryCircular:
            Gauge(value: p) { Image(systemName: "flame.fill") } currentValueLabel: { Text("\(e.snap.streak)") }.gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            VStack(alignment: .leading) { Label("\(e.snap.streak) day streak", systemImage: "flame.fill").font(.headline); Text("\(e.snap.todayMinutes) of \(e.snap.goalMinutes) min today").font(.caption) }
        default:
            VStack(alignment: .leading, spacing: 8) {
                HStack { Image(systemName: "flame.fill").foregroundStyle(e.snap.streak > 0 ? accent : .secondary); Spacer(); Text("STREAK").font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                Text("\(e.snap.streak)").font(.system(size: 44, weight: .semibold, design: .serif)) + Text(" days").font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 0)
                ProgressView(value: p).tint(accent)
                Text("\(e.snap.todayMinutes)/\(e.snap.goalMinutes) min today").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct NowReadingView: View {
    let e: Entry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if let title = e.snap.title {
            HStack(spacing: 14) {
                if family != .systemSmall {
                    Group { if let c = e.cover { Image(uiImage: c).resizable().aspectRatio(contentMode: .fill) } else { LinearGradient(colors: [Color(red: 0.17, green: 0.3, blue: 0.37), .black], startPoint: .top, endPoint: .bottom) } }
                        .frame(width: 78, height: 117).clipShape(RoundedRectangle(cornerRadius: 6)).shadow(radius: 4, y: 3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("NOW READING").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(title).font(.system(size: family == .systemSmall ? 16 : 18, weight: .semibold, design: .serif)).lineLimit(family == .systemSmall ? 3 : 2)
                    if let a = e.snap.author { Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 0)
                    if let ch = e.snap.chapter, !ch.isEmpty, family != .systemSmall { Text(ch).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    ProgressView(value: e.snap.percent).tint(accent)
                    Text("\(Int(e.snap.percent * 100))% · \(e.snap.todayMinutes)m today").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .widgetURL(e.snap.bookId.flatMap { URL(string: "folio://book/\($0)") })
        } else {
            VStack(alignment: .leading, spacing: 6) { FolioMark().frame(width: 30, height: 30); Text("Nothing on the go").font(.headline); Text("Open Folio to pick a book.").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FolioStreak", provider: Provider()) { e in StreakView(e: e).containerBackground(for: .widget) { Color(UIColor.systemBackground) } }
            .configurationDisplayName("Reading streak").description("Your streak and today's reading goal.")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}
struct NowReadingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FolioNowReading", provider: Provider()) { e in NowReadingView(e: e).containerBackground(for: .widget) { Color(UIColor.systemBackground) } }
            .configurationDisplayName("Now reading").description("Jump back into your current book.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main struct FolioWidgetBundle: WidgetBundle {
    var body: some Widget { NowReadingWidget(); StreakWidget(); ReadingLiveActivity() }
}
