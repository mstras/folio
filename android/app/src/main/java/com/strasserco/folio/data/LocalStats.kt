package com.strasserco.folio.data

import java.time.LocalDate
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt

object LocalStats {
    private val fmt = DateTimeFormatter.ISO_LOCAL_DATE

    fun compute(state: LState, todayStr: String? = null): Stats {
        val today = runCatching {
            if (!todayStr.isNullOrBlank()) LocalDate.parse(todayStr, fmt) else LocalDate.now()
        }.getOrElse { LocalDate.now() }
        val todayKey = today.format(fmt)
        val dailyGoal = state.settings.dailyGoalMinutes.coerceAtLeast(1)
        val yearlyGoal = state.settings.yearlyGoalBooks.coerceAtLeast(1)

        val secByDay = mutableMapOf<String, Int>()
        val monthPrefix = todayKey.take(7)
        val yearPrefix = todayKey.take(4)
        var totalSec = 0
        var yearSec = 0
        var monthSec = 0
        val monthBooksSec = mutableMapOf<String, Int>()
        val monthDays = mutableSetOf<String>()
        var pctGain = 0.0
        var pctSec = 0

        for (s in state.sessions.values) {
            if (s.seconds <= 0) continue
            secByDay[s.day] = (secByDay[s.day] ?: 0) + s.seconds
            totalSec += s.seconds
            if (s.day.startsWith(yearPrefix)) yearSec += s.seconds
            if (s.day.startsWith(monthPrefix)) {
                monthSec += s.seconds
                monthDays.add(s.day)
                monthBooksSec[s.bookId] = (monthBooksSec[s.bookId] ?: 0) + s.seconds
            }
            val dp = s.percentEnd - s.percentStart
            if (dp > 0.002 && s.seconds >= 60) {
                pctGain += dp
                pctSec += s.seconds
            }
        }

        val todayMinutes = ((secByDay[todayKey] ?: 0) / 60.0).roundToInt()

        val week = (6 downTo 0).map { offset ->
            val d = today.minusDays(offset.toLong()).format(fmt)
            DayMinutes(day = d, minutes = ((secByDay[d] ?: 0) / 60.0).roundToInt())
        }

        val days = (364 downTo 0).map { offset ->
            val d = today.minusDays(offset.toLong()).format(fmt)
            DayMinutes(day = d, minutes = ((secByDay[d] ?: 0) / 60.0).roundToInt())
        }

        val activeDays = secByDay.filterValues { it >= 60 }.keys.mapNotNull {
            runCatching { LocalDate.parse(it, fmt) }.getOrNull()
        }.sorted()

        var longest = 0
        var run = 0
        var prev: LocalDate? = null
        for (d in activeDays) {
            run = if (prev != null && prev.plusDays(1) == d) run + 1 else 1
            if (run > longest) longest = run
            prev = d
        }

        var current = 0
        var cursor = if ((secByDay[todayKey] ?: 0) >= 60) today else today.minusDays(1)
        while ((secByDay[cursor.format(fmt)] ?: 0) >= 60) {
            current++
            cursor = cursor.minusDays(1)
        }

        val yearStartMs = LocalDate.of(today.year, 1, 1)
            .atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli().toDouble()
        val finished = state.books.values
            .filter { !it.deleted && it.finishedAt >= yearStartMs }
            .sortedByDescending { it.finishedAt }
            .map { FinishedBook(id = it.id, title = it.title, authors = it.authors, finishedAt = it.finishedAt) }

        val monthBooks = monthBooksSec.entries
            .sortedByDescending { it.value }
            .take(10)
            .mapNotNull { (bookId, sec) ->
                val b = state.books[bookId] ?: return@mapNotNull null
                MonthBook(id = b.id, title = b.title, authors = b.authors, minutes = (sec / 60.0).roundToInt())
            }

        val totalMinutes = (totalSec / 60.0).roundToInt()
        val totalFinished = state.books.values.count { !it.deleted && it.finishedAt > 0.0 }
        val pph = if (pctSec >= 300) (pctGain / (pctSec / 3600.0)) else null

        val achievements = listOf(
            Achievement("first-page", "First page", "Log your first reading session", totalSec >= 60),
            Achievement("streak-7", "Week streak", "Read 7 days in a row", longest >= 7),
            Achievement("streak-30", "Month streak", "Read 30 days in a row", longest >= 30),
            Achievement("first-finish", "Cover to cover", "Finish your first book", totalFinished >= 1),
            Achievement("ten-hours", "Ten hours", "Read for 10 hours total", totalMinutes >= 600),
            Achievement("year-goal", "Year goal", "Reach your yearly book goal", finished.size >= yearlyGoal),
        )

        return Stats(
            today = StatsToday(day = todayKey, minutes = todayMinutes, goal = dailyGoal),
            streak = StatsStreak(current = current, longest = longest),
            week = week,
            days = days,
            year = StatsYear(minutes = (yearSec / 60.0).roundToInt(), finished = finished, goal = yearlyGoal),
            month = StatsMonth(minutes = (monthSec / 60.0).roundToInt(), books = monthBooks, activeDays = monthDays.size),
            totalMinutes = totalMinutes,
            percentPerHour = pph,
            achievements = achievements,
        )
    }
}
