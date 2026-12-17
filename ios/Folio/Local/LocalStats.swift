import Foundation

// Reading stats computed on the device (port of server/src/stats.js).

enum DayMath {
    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    static let fmt: DateFormatter = {
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static func add(_ day: String, _ n: Int) -> String {
        guard let d = fmt.date(from: day), let r = cal.date(byAdding: .day, value: n, to: d) else { return day }
        return fmt.string(from: r)
    }
    static func startMs(_ day: String) -> Double { (fmt.date(from: day)?.timeIntervalSince1970 ?? 0) * 1000 }
    static var todayLocal: String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}

extension LocalBackend {
    func computeStats(today t: String?) -> Stats {
        let st = store.state
        let settings = st.settings
        let today = (t ?? "").reTest("^\\d{4}-\\d{2}-\\d{2}$") ? t! : DayMath.todayLocal
        let sessions = st.sessions.values
        var secsByDay: [String: Int] = [:]
        for s in sessions { secsByDay[s.day, default: 0] += s.seconds }
        func active(_ d: String) -> Bool { (secsByDay[d] ?? 0) >= 60 }

        var current = 0
        var cursor = active(today) ? today : DayMath.add(today, -1)
        while active(cursor) { current += 1; cursor = DayMath.add(cursor, -1) }
        var longest = 0, run = 0
        var prev: String?
        for d in secsByDay.keys.filter(active).sorted() {
            run = (prev.map { DayMath.add($0, 1) == d } ?? false) ? run + 1 : 1
            longest = max(longest, run); prev = d
        }

        let days = (0...364).reversed().map { i -> DayMinutes in
            let d = DayMath.add(today, -i)
            return DayMinutes(day: d, minutes: Int((Double(secsByDay[d] ?? 0) / 60).rounded()))
        }
        let year = String(today.prefix(4)), month = String(today.prefix(7))
        let yearSecs = sessions.filter { $0.day.hasPrefix(year) }.reduce(0) { $0 + $1.seconds }
        let monthSecs = sessions.filter { $0.day.hasPrefix(month) }.reduce(0) { $0 + $1.seconds }
        let totalSecs = sessions.reduce(0) { $0 + $1.seconds }
        let books = st.books.values.filter { !$0.deleted }
        let yStart = DayMath.startMs(year + "-01-01")
        let finishedYear = books.filter { $0.finishedAt >= yStart && $0.finishedAt > 0 }.sorted { $0.finishedAt > $1.finishedAt }
            .map { FinishedBook(id: $0.id, title: $0.title, authors: $0.authors, finished_at: $0.finishedAt) }
        var monthByBook: [String: Int] = [:]
        for s in sessions where s.day.hasPrefix(month) { monthByBook[s.bookId, default: 0] += s.seconds }
        let monthBooks = monthByBook.compactMap { id, secs -> (MonthBook, Int)? in
            guard let b = st.books[id] else { return nil }
            return (MonthBook(id: id, title: b.title, authors: b.authors, minutes: Int((Double(secs) / 60).rounded())), secs)
        }.sorted { $0.1 > $1.1 }.map(\.0)

        let since = DayMath.add(today, -30)
        let paced = sessions.filter { $0.day >= since && $0.percentEnd > $0.percentStart }
        let dp = paced.reduce(0.0) { $0 + ($1.percentEnd - $1.percentStart) }, ps = paced.reduce(0) { $0 + $1.seconds }
        let pph: Double? = ps > 600 ? dp / (Double(ps) / 3600) : nil

        let hours = Double(totalSecs) / 3600
        let finishedCount = books.filter { $0.finishedAt > 0 }.count
        let achievements = [
            Achievement(id: "first-session", title: "First page", desc: "Read for the first time", earned: totalSecs > 0),
            Achievement(id: "first-book", title: "The End", desc: "Finish a book", earned: finishedCount > 0),
            Achievement(id: "streak-7", title: "Week streak", desc: "Read 7 days in a row", earned: longest >= 7),
            Achievement(id: "streak-30", title: "Habit formed", desc: "Read 30 days in a row", earned: longest >= 30),
            Achievement(id: "streak-100", title: "Centurion", desc: "Read 100 days in a row", earned: longest >= 100),
            Achievement(id: "hours-10", title: "Ten hours", desc: "Read for 10 hours total", earned: hours >= 10),
            Achievement(id: "hours-100", title: "Bookworm", desc: "Read for 100 hours total", earned: hours >= 100),
            Achievement(id: "books-10", title: "Shelf builder", desc: "Finish 10 books", earned: finishedCount >= 10),
            Achievement(id: "goal", title: "Goal crushed", desc: "Hit your yearly goal", earned: finishedYear.count >= settings.yearlyGoalBooks),
        ]
        return Stats(
            today: .init(day: today, minutes: Int((Double(secsByDay[today] ?? 0) / 60).rounded()), goal: settings.dailyGoalMinutes),
            streak: .init(current: current, longest: longest),
            week: Array(days.suffix(7)), days: days,
            year: .init(minutes: Int((Double(yearSecs) / 60).rounded()), finished: finishedYear, goal: settings.yearlyGoalBooks),
            month: .init(minutes: Int((Double(monthSecs) / 60).rounded()), books: monthBooks, activeDays: days.filter { $0.day.hasPrefix(month) && $0.minutes > 0 }.count),
            totalMinutes: Int((Double(totalSecs) / 60).rounded()),
            percentPerHour: pph,
            achievements: achievements)
    }
}
