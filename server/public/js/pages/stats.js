import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get, localDay } from '../api.js';
import { Icon } from '../icons.js';
import { fmtMinutes } from '../ui.js';

const level = (m) => (m <= 0 ? 0 : m < 10 ? 1 : m < 25 ? 2 : m < 50 ? 3 : 4);

export function Stats() {
  const [s, setS] = useState(null); const [err, setErr] = useState('');
  useEffect(() => { get(`/api/stats?today=${localDay()}`).then(setS).catch(e => setErr(e.message)); }, []);
  if (err) return html`<div class="error">${err}</div>`;
  if (!s) return html`<h1 class="page-title">Reading</h1><div class="stat-grid">${[1, 2, 3, 4].map(() => html`<div class="card skeleton" style="height:150px"></div>`)}</div>`;
  const todayPct = Math.min(100, Math.round((s.today.minutes / Math.max(1, s.today.goal)) * 100));
  const yearPct = Math.min(100, Math.round((s.year.finished.length / Math.max(1, s.year.goal)) * 100));
  const maxWeek = Math.max(s.today.goal, ...s.week.map(d => d.minutes));
  const monthName = new Date().toLocaleDateString(undefined, { month: 'long' });
  // Pad heatmap so columns start on Sunday
  const pad = new Date(s.days[0].day + 'T12:00:00').getDay();
  return html`<div>
    <h1 class="page-title">Reading</h1>
    <div class="stat-grid">
      <div class="card stat row" style="gap:20px">
        <div class="ring" style=${{ '--p': todayPct }}><div><div style="font:600 26px var(--display)">${s.today.minutes}</div><div class="muted" style="font-size:12px">of ${s.today.goal} min</div></div></div>
        <div><div class="eyebrow">Today</div><div style="margin-top:8px;font-weight:600">${todayPct >= 100 ? 'Goal reached ✨' : `${s.today.goal - s.today.minutes} min to go`}</div></div>
      </div>
      <div class="card stat"><div class="eyebrow row" style="gap:6px"><span style="color:var(--accent);display:flex">${Icon.flame()}</span>Streak</div><div class="big">${s.streak.current}<small>day${s.streak.current === 1 ? '' : 's'}</small></div><div class="muted" style="margin-top:8px;font-size:13px">Longest: ${s.streak.longest} days</div></div>
      <div class="card stat row" style="gap:20px">
        <div class="ring" style=${{ '--p': yearPct }}><div><div style="font:600 26px var(--display)">${s.year.finished.length}</div><div class="muted" style="font-size:12px">of ${s.year.goal}</div></div></div>
        <div><div class="eyebrow">${new Date().getFullYear()} goal</div><div style="margin-top:8px;font-weight:600">${fmtMinutes(s.year.minutes)} read</div></div>
      </div>
      <div class="card stat"><div class="eyebrow">All time</div><div class="big">${Math.round(s.totalMinutes / 60)}<small>hours</small></div><div class="muted" style="margin-top:8px;font-size:13px">${s.percentPerHour ? `Pace ≈ ${s.percentPerHour.toFixed(1)}% of a book per hour` : 'Pace appears after a few sessions'}</div></div>
    </div>

    <section class="section card" style="padding:24px">
      <div class="section-head"><h2>This week</h2><span class="muted">${fmtMinutes(s.week.reduce((n, d) => n + d.minutes, 0))}</span></div>
      <div class="week">${s.week.map(d => html`<div class=${'col' + (d.minutes < s.today.goal ? ' dim' : '')} title=${`${d.minutes} min`}><div style=${{ height: `${Math.max(2, (d.minutes / maxWeek) * 100)}%` }}></div><span>${new Date(d.day + 'T12:00:00').toLocaleDateString(undefined, { weekday: 'narrow' })}</span></div>`)}</div>
    </section>

    <section class="section card" style="padding:24px">
      <div class="section-head"><h2>Reading calendar</h2><span class="muted">${s.days.filter(d => d.minutes).length} active days this year</span></div>
      <div class="heat">${Array.from({ length: pad }, () => html`<i style="visibility:hidden"></i>`)}${s.days.map(d => html`<i data-l=${level(d.minutes)} title=${`${d.day}: ${d.minutes} min`}></i>`)}</div>
    </section>

    <section class="section">
      <div class="section-head"><div><h2>${monthName} wrap</h2><div class="sub">${fmtMinutes(s.month.minutes)} across ${s.month.activeDays} days</div></div></div>
      ${s.month.books.length ? html`<div class="card" style="padding:8px 20px">${s.month.books.map(b => html`<div class="src-row"><div class="grow"><div style="font-weight:600">${b.title}</div><div class="muted" style="font-size:13px">${b.authors}</div></div><span class="muted">${fmtMinutes(b.minutes)}</span></div>`)}</div>`
        : html`<div class="empty">No reading logged this month yet.</div>`}
    </section>

    ${s.year.finished.length > 0 && html`<section class="section"><div class="section-head"><h2>Finished this year</h2></div>
      <div class="card" style="padding:8px 20px">${s.year.finished.map(b => html`<div class="src-row"><div class="grow"><div style="font-weight:600">${b.title}</div><div class="muted" style="font-size:13px">${b.authors}</div></div><span class="muted">${new Date(b.finished_at).toLocaleDateString()}</span></div>`)}</div></section>`}

    <section class="section"><div class="section-head"><h2>Achievements</h2><span class="muted">${s.achievements.filter(a => a.earned).length} of ${s.achievements.length}</span></div>
      <div class="ach">${s.achievements.map(a => html`<div class=${a.earned ? 'on' : ''}><span class="medal">${Icon.star({ size: 18 })}</span><div><div style="font-weight:600">${a.title}</div><div class="muted" style="font-size:12.5px">${a.desc}</div></div></div>`)}</div>
    </section>
  </div>`;
}
