import SwiftUI
import Charts

struct Ring: View {
    let progress: Double; let value: String; let caption: String
    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 10)
            Circle().trim(from: 0, to: min(1, progress)).stroke(Theme.accent, style: .init(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) { Text(value).font(Theme.display(24)); Text(caption).font(.caption2).foregroundStyle(.secondary) }
        }.frame(width: 96, height: 96)
    }
}

struct StatsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView {
            if let s = model.stats { content(s).padding(20) } else { ProgressView().padding(80) }
        }
        .background(Theme.background)
        .navigationTitle("Reading")
        .refreshable { await model.refresh() }
    }

    @ViewBuilder func content(_ s: Stats) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                HStack(spacing: 14) {
                    Ring(progress: Double(s.today.minutes) / Double(max(1, s.today.goal)), value: "\(s.today.minutes)", caption: "of \(s.today.goal) min")
                    VStack(alignment: .leading) { Text("TODAY").font(.caption2.weight(.semibold)).kerning(1).foregroundStyle(.secondary); Text(s.today.minutes >= s.today.goal ? "Goal reached" : "\(s.today.goal - s.today.minutes) min to go").font(.subheadline.weight(.semibold)) }
                }.frame(maxWidth: .infinity, alignment: .leading).card()
                VStack(alignment: .leading, spacing: 6) {
                    Label("STREAK", systemImage: "flame.fill").font(.caption2.weight(.semibold)).kerning(1).foregroundStyle(Theme.accent)
                    Text("\(s.streak.current)").font(Theme.display(40)) + Text(" days").font(.subheadline).foregroundColor(.secondary)
                    Text("Longest: \(s.streak.longest) days").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).card()
                HStack(spacing: 14) {
                    Ring(progress: Double(s.year.finished.count) / Double(max(1, s.year.goal)), value: "\(s.year.finished.count)", caption: "of \(s.year.goal)")
                    VStack(alignment: .leading) { Text("\(String(Calendar.current.component(.year, from: .now))) GOAL").font(.caption2.weight(.semibold)).kerning(1).foregroundStyle(.secondary); Text("\(formatMinutes(s.year.minutes)) read").font(.subheadline.weight(.semibold)) }
                }.frame(maxWidth: .infinity, alignment: .leading).card()
                VStack(alignment: .leading, spacing: 6) {
                    Text("ALL TIME").font(.caption2.weight(.semibold)).kerning(1).foregroundStyle(.secondary)
                    Text("\(s.totalMinutes / 60)").font(Theme.display(40)) + Text(" hours").font(.subheadline).foregroundColor(.secondary)
                    Text(s.percentPerHour.map { String(format: "≈ %.1f%% of a book per hour", $0) } ?? "Pace appears after a few sessions").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).card()
            }

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "This week") { Text(formatMinutes(s.week.reduce(0) { $0 + $1.minutes })).foregroundStyle(.secondary) }
                Chart(s.week) { d in
                    BarMark(x: .value("Day", String(weekday(d.day).prefix(1))), y: .value("Minutes", d.minutes))
                        .foregroundStyle(d.minutes >= s.today.goal ? Theme.accent : Color.secondary.opacity(0.35)).cornerRadius(6)
                    RuleMark(y: .value("Goal", s.today.goal)).foregroundStyle(Theme.accent.opacity(0.4)).lineStyle(.init(lineWidth: 1, dash: [4, 4]))
                }.frame(height: 150).chartYAxis(.hidden)
            }.card()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Reading calendar") { Text("\(s.days.filter { $0.minutes > 0 }.count) days").foregroundStyle(.secondary) }
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(rows: Array(repeating: GridItem(.fixed(12), spacing: 3), count: 7), spacing: 3) {
                            ForEach(0..<leadingPad(s), id: \.self) { _ in Color.clear.frame(width: 12, height: 12) }
                            ForEach(s.days) { d in RoundedRectangle(cornerRadius: 3).fill(heat(d.minutes)).frame(width: 12, height: 12).id(d.day) }
                        }
                    }.onAppear { proxy.scrollTo(s.days.last?.day, anchor: .trailing) }
                }
            }.card()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "\(Date.now.formatted(.dateTime.month(.wide))) wrap", subtitle: "\(formatMinutes(s.month.minutes)) across \(s.month.activeDays) days")
                if s.month.books.isEmpty { Text("No reading logged this month yet.").foregroundStyle(.secondary) }
                ForEach(s.month.books) { b in
                    HStack { VStack(alignment: .leading) { Text(b.title).font(.subheadline.weight(.semibold)); Text(b.authors).font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(formatMinutes(b.minutes)).foregroundStyle(.secondary) }
                    Divider()
                }
            }.card()

            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Achievements") { Text("\(s.achievements.filter(\.earned).count) of \(s.achievements.count)").foregroundStyle(.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(s.achievements) { a in
                        HStack(spacing: 10) {
                            Image(systemName: "star.fill").font(.footnote).frame(width: 34, height: 34)
                                .background(a.earned ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xffd48a), Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.secondary.opacity(0.2)), in: Circle())
                                .foregroundStyle(a.earned ? Color(hex: 0x3a2205) : .secondary)
                            VStack(alignment: .leading) { Text(a.title).font(.footnote.weight(.semibold)); Text(a.desc).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                            Spacer(minLength: 0)
                        }.opacity(a.earned ? 1 : 0.55).card(padding: 10, radius: 14)
                    }
                }
            }
        }
    }
    func weekday(_ day: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = .init(identifier: "en_US_POSIX")
        guard let d = f.date(from: day) else { return "" }
        return d.formatted(.dateTime.weekday(.abbreviated))
    }
    func leadingPad(_ s: Stats) -> Int {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = .init(identifier: "en_US_POSIX")
        guard let first = s.days.first, let d = f.date(from: first.day) else { return 0 }
        return Calendar(identifier: .gregorian).component(.weekday, from: d) - 1
    }
    func heat(_ m: Int) -> Color { m <= 0 ? Color.secondary.opacity(0.15) : m < 10 ? Theme.accent.opacity(0.3) : m < 25 ? Theme.accent.opacity(0.55) : m < 50 ? Theme.accent.opacity(0.8) : Theme.accent }
}
