import ActivityKit
import WidgetKit
import SwiftUI

struct ReadingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingActivityAttributes.self) { ctx in
            // Lock Screen / banner
            HStack(spacing: 14) {
                FolioMark().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ctx.attributes.title).font(.system(.headline, design: .serif)).lineLimit(1)
                    Text(ctx.state.detail.isEmpty ? ctx.attributes.author : ctx.state.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    ProgressView(value: ctx.state.percent).tint(Brand.main)
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(ctx.state.percent * 100))%").font(.title3.weight(.semibold).monospacedDigit())
                    Text("\(ctx.state.minutesToday)/\(ctx.state.goalMinutes)m").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .activityBackgroundTint(Color(uiColor: .systemBackground).opacity(0.9))
            .widgetURL(URL(string: "folio://book/\(ctx.attributes.bookId)"))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { FolioMark().frame(width: 34, height: 34).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) {
                    Image(systemName: ctx.attributes.isAudio ? (ctx.state.playing ? "waveform" : "pause.fill") : "book.fill").foregroundStyle(Brand.main).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) { Text(ctx.attributes.title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1); Text(ctx.state.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                DynamicIslandExpandedRegion(.bottom) { ProgressView(value: ctx.state.percent).tint(Brand.main).padding(.horizontal, 6) }
            } compactLeading: {
                FolioMark().frame(width: 18, height: 18)
            } compactTrailing: {
                Text("\(Int(ctx.state.percent * 100))%").font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.main)
            } minimal: {
                FolioMark().frame(width: 16, height: 16)
            }
            .widgetURL(URL(string: "folio://book/\(ctx.attributes.bookId)"))
            .keylineTint(Brand.main)
        }
    }
}
