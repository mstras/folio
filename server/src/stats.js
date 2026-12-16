import { db, getSettings } from './db.js';

const dayStr = (d) => d.toISOString().slice(0, 10);
const addDays = (s, n) => { const d = new Date(s + 'T12:00:00Z'); d.setUTCDate(d.getUTCDate() + n); return dayStr(d); };

export function computeStats(today) {
  const settings = getSettings();
  today = /^\d{4}-\d{2}-\d{2}$/.test(today || '') ? today : dayStr(new Date());
  const yearAgo = addDays(today, -370);
  const byDay = new Map(db.prepare('SELECT day, SUM(seconds) s, SUM(pages) p FROM sessions WHERE day >= ? GROUP BY day').all(yearAgo).map(r => [r.day, { seconds: r.s, pages: r.p }]));
  const active = (d) => (byDay.get(d)?.seconds || 0) >= 60;

  // Streaks
  let current = 0; let cursor = active(today) ? today : addDays(today, -1);
  while (active(cursor)) { current++; cursor = addDays(cursor, -1); }
  const allDays = db.prepare('SELECT day FROM sessions GROUP BY day HAVING SUM(seconds) >= 60 ORDER BY day').all().map(r => r.day);
  let longest = 0, run = 0, prev = null;
  for (const d of allDays) { run = prev && addDays(prev, 1) === d ? run + 1 : 1; longest = Math.max(longest, run); prev = d; }

  const days = [];
  for (let i = 364; i >= 0; i--) { const d = addDays(today, -i); days.push({ day: d, minutes: Math.round((byDay.get(d)?.seconds || 0) / 60) }); }
  const week = days.slice(-7);
  const year = today.slice(0, 4), month = today.slice(0, 7);
  const sum = (q, ...a) => db.prepare(q).get(...a);
  const yearSecs = sum('SELECT COALESCE(SUM(seconds),0) s FROM sessions WHERE day LIKE ?', year + '%').s;
  const monthSecs = sum('SELECT COALESCE(SUM(seconds),0) s FROM sessions WHERE day LIKE ?', month + '%').s;
  const totalSecs = sum('SELECT COALESCE(SUM(seconds),0) s FROM sessions').s;
  const yStart = Date.parse(year + '-01-01T00:00:00Z');
  const finishedYear = db.prepare('SELECT id, title, authors, finished_at FROM books WHERE finished_at >= ? ORDER BY finished_at DESC').all(yStart);
  const mStart = Date.parse(month + '-01T00:00:00Z');
  const monthBooks = db.prepare(`SELECT b.id, b.title, b.authors, SUM(s.seconds) secs FROM sessions s JOIN books b ON b.id = s.book_id WHERE s.day LIKE ? GROUP BY b.id ORDER BY secs DESC`).all(month + '%');

  // Pace: percent per hour over the last 30 days, per book where measurable
  const pace = sum(`SELECT COALESCE(SUM(percent_end - percent_start),0) dp, COALESCE(SUM(seconds),0) s FROM sessions WHERE day >= ? AND percent_end > percent_start`, addDays(today, -30));
  const percentPerHour = pace.s > 600 ? (pace.dp / (pace.s / 3600)) : null;

  const hours = totalSecs / 3600;
  const achievements = [
    { id: 'first-session', title: 'First page', desc: 'Read for the first time', earned: totalSecs > 0 },
    { id: 'first-book', title: 'The End', desc: 'Finish a book', earned: sum('SELECT COUNT(*) n FROM books WHERE finished_at > 0').n > 0 },
    { id: 'streak-7', title: 'Week streak', desc: 'Read 7 days in a row', earned: longest >= 7 },
    { id: 'streak-30', title: 'Habit formed', desc: 'Read 30 days in a row', earned: longest >= 30 },
    { id: 'streak-100', title: 'Centurion', desc: 'Read 100 days in a row', earned: longest >= 100 },
    { id: 'hours-10', title: 'Ten hours', desc: 'Read for 10 hours total', earned: hours >= 10 },
    { id: 'hours-100', title: 'Bookworm', desc: 'Read for 100 hours total', earned: hours >= 100 },
    { id: 'books-10', title: 'Shelf builder', desc: 'Finish 10 books', earned: sum('SELECT COUNT(*) n FROM books WHERE finished_at > 0').n >= 10 },
    { id: 'goal', title: 'Goal crushed', desc: 'Hit your yearly goal', earned: finishedYear.length >= settings.yearlyGoalBooks },
  ];

  return {
    today: { day: today, minutes: Math.round((byDay.get(today)?.seconds || 0) / 60), goal: settings.dailyGoalMinutes },
    streak: { current, longest },
    week, days,
    year: { minutes: Math.round(yearSecs / 60), finished: finishedYear, goal: settings.yearlyGoalBooks },
    month: { minutes: Math.round(monthSecs / 60), books: monthBooks.map(b => ({ ...b, minutes: Math.round(b.secs / 60) })), activeDays: days.filter(d => d.day.startsWith(month) && d.minutes > 0).length },
    totalMinutes: Math.round(totalSecs / 60),
    percentPerHour,
    achievements,
  };
}
