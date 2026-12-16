import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { get, prefs, setPrefs } from '../api.js';
import { Icon } from '../icons.js';
import { BookTile, BookDetail, Shelf, Link, navigate, ShelfView, ViewToggle } from '../ui.js';
import { useSources } from '../store.js';

const NAV_ICONS = [[/author/i, Icon.user], [/series/i, Icon.layers], [/(tag|genre|categor|subject|shelf|shelves|collection|librar)/i, Icon.tag], [/(new|recent|latest)/i, Icon.clock], [/(rated|popular|best|hot)/i, Icon.star], [/(read|deck|progress)/i, Icon.bookmark]];
const navIcon = (t) => (NAV_ICONS.find(([re]) => re.test(t))?.[1] || Icon.folder)({ size: 19 });

function trailKey(sid) { return `folio.trail.${sid}`; }
function getTrail(sid) { try { return JSON.parse(sessionStorage.getItem(trailKey(sid)) || '[]'); } catch { return []; } }
function setTrail(sid, t) { try { sessionStorage.setItem(trailKey(sid), JSON.stringify(t)); } catch {} }

function useInfinite(next, load) {
  const ref = useRef();
  useEffect(() => {
    if (!next || !ref.current) return;
    const io = new IntersectionObserver(([e]) => e.isIntersecting && load(), { rootMargin: '600px' });
    io.observe(ref.current); return () => io.disconnect();
  }, [next]);
  return ref;
}

function useLibraryView() {
  const [v, setV] = useState(prefs().libraryView || 'grid');
  return [v, (x) => { setPrefs({ libraryView: x }); setV(x); }];
}

function Entries({ entries, sourceId, onBook, onNav, view = 'grid' }) {
  const navs = entries.filter(e => e.kind === 'nav'); const books = entries.filter(e => e.kind === 'book');
  return html`
    ${navs.length > 0 && html`<div class="nav-tiles">${navs.map(e => html`<button class="nav-tile fade-in" key=${e.href} onClick=${() => onNav(e)}>
      <span class="ic">${e.thumbUrl ? html`<img src=${e.thumbUrl} alt="" loading="lazy" onError=${ev => ev.target.remove()} />` : navIcon(e.title)}</span>
      <span style="min-width:0"><div class="t">${e.title}</div>${e.summary && html`<div class="s">${e.summary}</div>`}</span></button>`)}</div>`}
    ${books.length > 0 && (view === 'shelf' ? html`<${ShelfView} entries=${books} onOpen=${onBook} />` : html`<div class="grid">${books.map(e => html`<${BookTile} key=${e.id} entry=${e} onOpen=${onBook} />`)}</div>`)}`;
}

export function Library({ sourceId, url }) {
  const sources = useSources();
  const [feed, setFeed] = useState(null); const [err, setErr] = useState(''); const [more, setMore] = useState(false);
  const [detail, setDetail] = useState(null); const [q, setQ] = useState('');
  const [view, setView] = useLibraryView();

  useEffect(() => { if (!sourceId && sources?.length) navigate(`/library/${sources[0].id}`, { replace: true }); }, [sources, sourceId]);
  useEffect(() => {
    if (!sourceId) return;
    setFeed(null); setErr('');
    get(`/api/sources/${sourceId}/feed${url ? `?url=${encodeURIComponent(url)}` : ''}`).then(f => {
      setFeed(f);
      let trail = getTrail(sourceId);
      if (!url) trail = [];
      else { const i = trail.findIndex(t => t.url === url); trail = i >= 0 ? trail.slice(0, i + 1) : [...trail, { url, title: f.title || 'Catalog' }]; }
      setTrail(sourceId, trail);
    }).catch(e => setErr(e.message));
  }, [sourceId, url]);

  const loadMore = async () => {
    if (!feed?.links?.next || more) return; setMore(true);
    try { const f = await get(`/api/sources/${sourceId}/feed?url=${encodeURIComponent(feed.links.next)}`); setFeed(cur => ({ ...cur, entries: [...cur.entries, ...f.entries], links: f.links })); }
    catch (e) { setErr(e.message); } finally { setMore(false); }
  };
  const sentinel = useInfinite(feed?.links?.next, loadMore);
  const openNav = (e) => navigate(`/library/${sourceId}?url=${encodeURIComponent(e.href)}`);
  const source = sources?.find(s => s.id === sourceId);
  const trail = sourceId ? getTrail(sourceId) : [];

  if (sources && !sources.length) return html`<div class="empty">No libraries yet. <${Link} to="/settings" style="color:var(--accent)">Add one in Settings<//>.</div>`;
  return html`<div>
    <div class="lib-head">
      <h1 class="page-title grow">${source?.name || 'Library'}</h1>
      <form class="search-box" onSubmit=${e => { e.preventDefault(); if (q.trim()) navigate(`/search?q=${encodeURIComponent(q.trim())}&source=${sourceId}`); }}>
        ${Icon.search()}<input class="input" placeholder=${`Search ${source?.name || ''}`} value=${q} onInput=${e => setQ(e.target.value)} />
      </form>
    </div>
    ${sources?.length > 1 && html`<div class="tabs">${sources.map(s => html`<${Link} to=${`/library/${s.id}`} class=${'chip' + (s.id === sourceId ? ' on' : '')}>${s.name}<//>`)}</div>`}
    <div class="crumbs">
      <button onClick=${() => navigate(`/library/${sourceId}`)} class=${!url ? 'cur' : ''}>Home</button>
      ${trail.map((t, i) => html`<span class="faint">/</span><button class=${i === trail.length - 1 ? 'cur' : ''} onClick=${() => navigate(`/library/${sourceId}?url=${encodeURIComponent(t.url)}`)}>${t.title}</button>`)}
      <span class="grow"></span>
      ${feed?.entries?.some(e => e.kind === 'book') && html`<${ViewToggle} value=${view} onChange=${setView} />`}
      <button class="icon-btn" title="Refresh" onClick=${() => { setFeed(null); get(`/api/sources/${sourceId}/feed?refresh=1${url ? `&url=${encodeURIComponent(url)}` : ''}`).then(setFeed).catch(e => setErr(e.message)); }}>${Icon.refresh()}</button>
    </div>
    ${err && html`<div class="error">${err}</div>`}
    ${!feed && !err && html`<div class="grid">${Array.from({ length: 12 }, () => html`<div class="cover skeleton"></div>`)}</div>`}
    ${feed && html`
      ${feed.groups?.map(g => g.entries.length > 0 && html`<section class="section" style="margin-top:0;margin-bottom:34px">
        <div class="section-head"><h2>${g.title}</h2>${g.href && html`<button class="btn sm" onClick=${() => openNav({ href: g.href })}>See all</button>`}</div>
        <${Shelf}>${g.entries.filter(e => e.kind === 'book').map(e => html`<${BookTile} entry=${e} onOpen=${setDetail} />`)}<//>
      </section>`)}
      <${Entries} entries=${feed.entries} sourceId=${sourceId} onBook=${setDetail} onNav=${openNav} view=${view} />
      ${!feed.entries.length && !feed.groups?.length && html`<div class="empty">This shelf is empty.</div>`}
      <div ref=${sentinel} style="display:grid;place-items:center;padding:30px">${more && html`<div class="spin"></div>`}</div>`}
    ${detail && html`<${BookDetail} entry=${{ ...detail, sourceName: source?.name }} onClose=${() => setDetail(null)} />`}
  </div>`;
}

export function RecentPage() {
  const [data, setData] = useState(null); const [detail, setDetail] = useState(null); const [filter, setFilter] = useState(0);
  const [view, setView] = useLibraryView();
  const sources = useSources();
  const load = (refresh) => get(`/api/recent?limit=100${refresh ? '&refresh=1' : ''}`).then(setData).catch(e => setData({ items: [], errors: [{ error: e.message }] }));
  useEffect(() => { load(); }, []);
  const items = (data?.items || []).filter(e => !filter || e.sourceId === filter);
  return html`<div>
    <div class="lib-head"><h1 class="page-title grow">Recently added</h1><${ViewToggle} value=${view} onChange=${setView} /><button class="btn sm" onClick=${() => { setData(null); load(true); }}>${Icon.refresh()} Refresh</button></div>
    ${sources?.length > 1 && html`<div class="tabs"><button class=${'chip' + (!filter ? ' on' : '')} onClick=${() => setFilter(0)}>All</button>${sources.map(s => html`<button class=${'chip' + (filter === s.id ? ' on' : '')} onClick=${() => setFilter(s.id)}>${s.name}</button>`)}</div>`}
    ${data?.errors?.map(e => html`<div class="error" style="margin:10px 0">${e.source ? e.source + ': ' : ''}${e.error}</div>`)}
    <div style="height:18px"></div>
    ${!data ? html`<div class="grid">${Array.from({ length: 18 }, () => html`<div class="cover skeleton"></div>`)}</div>`
      : view === 'shelf' ? html`<${ShelfView} entries=${items} onOpen=${setDetail} />`
      : html`<div class="grid">${items.map(e => html`<${BookTile} key=${e.sourceId + e.id} entry=${e} showNew onOpen=${x => (x.kind === 'nav' ? navigate(`/library/${x.sourceId}?url=${encodeURIComponent(x.href)}`) : setDetail(x))} />`)}</div>`}
    ${detail && html`<${BookDetail} entry=${detail} onClose=${() => setDetail(null)} />`}
  </div>`;
}

export function SearchPage({ q }) {
  const [term, setTerm] = useState(q); const [data, setData] = useState(null); const [detail, setDetail] = useState(null);
  const source = new URLSearchParams(location.search).get('source');
  useEffect(() => { setTerm(q); if (!q) return setData({ results: [] }); setData(null); get(`/api/search?q=${encodeURIComponent(q)}${source ? `&source=${source}` : ''}`).then(setData).catch(e => setData({ results: [], error: e.message })); }, [q, source]);
  return html`<div>
    <h1 class="page-title">Search</h1>
    <form class="search-box" style="width:min(560px,100%);margin-top:18px" onSubmit=${e => { e.preventDefault(); navigate(`/search?q=${encodeURIComponent(term.trim())}`); }}>
      ${Icon.search()}<input class="input" style="height:50px" placeholder="Title, author, series…" value=${term} onInput=${e => setTerm(e.target.value)} autofocus />
    </form>
    ${!data && html`<div style="padding:40px;display:grid;place-items:center"><div class="spin"></div></div>`}
    ${data?.error && html`<div class="error">${data.error}</div>`}
    ${data?.results.map(r => html`<section class="section">
      <div class="section-head"><div><h2>${r.source.name}</h2><div class="sub">${r.error || `${r.entries.length} result${r.entries.length === 1 ? '' : 's'}`}</div></div></div>
      ${r.entries.length > 0 && html`<${Entries} entries=${r.entries.map(e => ({ ...e, sourceName: r.source.name }))} onBook=${setDetail} onNav=${e => navigate(`/library/${r.source.id}?url=${encodeURIComponent(e.href)}`)} />`}
    </section>`)}
    ${data && q && data.results.every(r => !r.entries.length) && html`<div class="empty" style="margin-top:30px">No matches for “${q}”.</div>`}
    ${detail && html`<${BookDetail} entry=${detail} onClose=${() => setDetail(null)} />`}
  </div>`;
}
