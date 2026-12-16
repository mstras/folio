import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get, localDay } from '../api.js';
import { Icon } from '../icons.js';
import { Cover, BookTile, Shelf, ShelfSkeleton, BookDetail, Link, navigate, fmtMinutes, timeAgo } from '../ui.js';
import { useSources } from '../store.js';

const greeting = () => { const h = new Date().getHours(); return h < 5 ? 'Late night reading' : h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening'; };

function StreakPill({ stats }) {
  if (!stats) return null;
  const pct = Math.min(100, Math.round((stats.today.minutes / Math.max(1, stats.today.goal)) * 100));
  return html`<${Link} to="/stats" class="pill" title="Today's reading">
    <span style=${{ width: 18, height: 18, borderRadius: '50%', background: `conic-gradient(var(--accent) ${pct}%, var(--line-2) 0)`, display: 'grid', placeItems: 'center' }}><span style="width:10px;height:10px;border-radius:50%;background:var(--card)"></span></span>
    ${stats.today.minutes}/${stats.today.goal}m
    <span style="width:1px;height:16px;background:var(--line-2)"></span>
    <span style=${{ color: stats.streak.current ? 'var(--accent)' : 'var(--faint)', display: 'flex' }}>${Icon.flame()}</span>${stats.streak.current}
  <//>`;
}

function Hero({ book, stats }) {
  const [glow, setGlow] = useState(null);
  if (!book) return html`<div class="hero-empty fade-in">
    <div class="eyebrow">Start something new</div>
    <h1 class="page-title" style="margin:10px 0 8px">Nothing on the go yet.</h1>
    <p class="muted" style="margin:0 0 20px;max-width:520px">Pick something from your recently added books below, or browse your libraries.</p>
    <${Link} to="/library" class="btn primary">${Icon.library({ size: 18 })} Browse libraries<//>
  </div>`;
  const pct = Math.round((book.progress.percent || 0) * 100);
  const left = stats?.percentPerHour && book.format !== 'audio' ? Math.round(((1 - book.progress.percent) * 100 / stats.percentPerHour) * 60) : null;
  return html`<section class="hero fade-in" style=${glow ? { boxShadow: `0 30px 80px -40px ${glow}` } : null}>
    <div class="hero-bg" style=${book.coverUrl ? { backgroundImage: `url("${book.coverUrl}")` } : { background: glow || 'var(--accent-soft)' }}></div>
    <${Link} to=${`/read/${book.id}`}><${Cover} src=${book.coverUrl} title=${book.title} author=${book.authors} onColor=${setGlow} /><//>
    <div>
      <div class="eyebrow">${book.format === 'audio' ? 'Continue listening' : 'Continue reading'}</div>
      <h1>${book.title}</h1>
      <div class="by">${book.authors}</div>
      <div class="meta">
        <span><b>${pct}%</b> complete</span>
        ${book.progress.chapterTitle && html`<span>${book.progress.chapterTitle}</span>`}
        ${left != null && left > 0 && left < 6000 && html`<span><b>~${fmtMinutes(left)}</b> left</span>`}
        ${book.progress.updatedAt > 0 && html`<span>${timeAgo(book.progress.updatedAt)}</span>`}
      </div>
      <div class="bar"><i style=${{ width: `${pct}%` }}></i></div>
      <div class="actions">
        <${Link} to=${`/read/${book.id}`} class="btn primary">${book.format === 'audio' ? Icon.headphones({ size: 18 }) : Icon.play({ size: 16 })} Resume<//>
        ${book.recapOffer && html`<${Link} to=${`/read/${book.id}?recap=1`} class="btn">${Icon.sparkle({ size: 18 })} Story so far<//>`}
      </div>
    </div>
  </section>`;
}

function LibraryCard({ source, covers }) {
  return html`<${Link} to=${`/library/${source.id}`} class="lib-card fade-in">
    <div class="fan">${(covers.length ? covers : [{}, {}, {}]).slice(0, 3).map((c, i) => html`<${Cover} key=${i} src=${c.thumbUrl} title=${c.title || source.name} author="" />`)}</div>
    <div style="min-width:0">
      <h3>${source.name}</h3>
      <div class="type">${{ 'calibre-web': 'Calibre-Web', calibre: 'Calibre', komga: 'Komga', kavita: 'Kavita', audiobookshelf: 'Audiobookshelf' }[source.type] || 'OPDS catalog'}</div>
      ${source.error ? html`<div class="error" style="margin-top:10px;font-size:12.5px;padding:8px 10px">${source.error}</div>`
        : html`<div class="chips">${source.shortcuts.slice(0, 5).map(s => html`<span class="chip" onClick=${e => { e.preventDefault(); e.stopPropagation(); navigate(`/library/${source.id}?url=${encodeURIComponent(s.href)}`); }}>${s.title}</span>`)}</div>`}
    </div>
  <//>`;
}

export function Home() {
  const sources = useSources();
  const [reading, setReading] = useState(null);
  const [recent, setRecent] = useState(null);
  const [stats, setStats] = useState(null);
  const [detail, setDetail] = useState(null);
  const [q, setQ] = useState('');

  useEffect(() => {
    get('/api/books?status=reading').then(setReading).catch(() => setReading([]));
    get('/api/recent?limit=40').then(setRecent).catch(e => setRecent({ items: [], errors: [{ error: e.message }] }));
    get(`/api/stats?today=${localDay()}`).then(setStats).catch(() => {});
  }, []);

  const hero = reading?.[0];
  const others = (reading || []).slice(1);
  const coversBySource = (id) => (recent?.items || []).filter(e => e.sourceId === id && e.thumbUrl);

  if (sources && sources.length === 0) return html`<div class="hero-empty fade-in">
    <div style="margin-bottom:18px">${Icon.logo({ size: 56 })}</div>
    <div class="eyebrow">Welcome to Folio</div>
    <h1 class="page-title" style="margin:10px 0 8px">Connect your first library</h1>
    <p class="muted" style="margin:0 0 20px;max-width:560px">Add your Calibre-Web, Komga or Kavita OPDS address and your newest books will show up right here.</p>
    <${Link} to="/settings" class="btn primary">${Icon.plus()} Add a library<//>
  </div>`;

  return html`<div>
    <div class="home-top">
      <div><h1 class="page-title">${greeting()}</h1><div class="date">${new Date().toLocaleDateString(undefined, { weekday: 'long', month: 'long', day: 'numeric' })}</div></div>
      <form class="search-box" onSubmit=${e => { e.preventDefault(); if (q.trim()) navigate(`/search?q=${encodeURIComponent(q.trim())}`); }}>
        ${Icon.search()}<input class="input" placeholder="Search all libraries" value=${q} onInput=${e => setQ(e.target.value)} />
      </form>
      <${StreakPill} stats=${stats} />
    </div>

    ${reading === null ? html`<div class="hero skeleton" style="min-height:300px"></div>` : html`<${Hero} book=${hero} stats=${stats} />`}

    <section class="section">
      <div class="section-head">
        <div><h2>Recently added</h2><div class="sub">The newest arrivals across ${sources?.length > 1 ? `your ${sources.length} libraries` : 'your library'}</div></div>
        <${Link} to="/recent" class="btn sm">See all<//>
      </div>
      ${recent === null ? html`<${ShelfSkeleton} />` : recent.items.length
        ? html`<${Shelf}>${recent.items.map(e => html`<${BookTile} key=${e.sourceId + e.id} entry=${e} showNew onOpen=${x => (x.kind === 'nav' ? navigate(`/library/${x.sourceId}?url=${encodeURIComponent(x.href)}`) : setDetail(x))} />`)}<//>`
        : html`<div class="empty">No recently added feed found.${recent.errors?.length ? html`<div class="error" style="margin-top:12px">${recent.errors.map(e => html`<div>${e.source ? e.source + ': ' : ''}${e.error}</div>`)}</div>` : ''}</div>`}
    </section>

    <section class="section">
      <div class="section-head"><div><h2>Your libraries</h2><div class="sub">Jump straight into authors, series and shelves</div></div><${Link} to="/settings" class="btn sm">${Icon.plus()} Add<//></div>
      ${sources === null ? html`<div class="libs"><div class="lib-card skeleton" style="height:156px"></div><div class="lib-card skeleton" style="height:156px"></div></div>`
        : html`<div class="libs">${sources.map(s => html`<${LibraryCard} key=${s.id} source=${s} covers=${coversBySource(s.id)} />`)}</div>`}
    </section>
    ${others.length > 0 && html`<section class="section">
      <div class="section-head"><div><h2>Keep reading</h2><div class="sub">Pick up where you left off</div></div><${Link} to="/books" class="btn sm">Manage<//></div>
      <${Shelf}>${others.map(b => html`<${BookTile} key=${b.id} entry=${{ ...b, authors: [b.authors], coverUrl: b.coverUrl, thumbUrl: b.coverUrl, percent: b.progress.percent, format: b.format }} onOpen=${() => navigate(`/read/${b.id}`)} />`)}<//>
    </section>`}

    ${detail && html`<${BookDetail} entry=${detail} onClose=${() => setDetail(null)} />`}
  </div>`;
}
