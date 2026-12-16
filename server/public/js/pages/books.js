import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get, post, del, prefs, setPrefs } from '../api.js';
import { Icon } from '../icons.js';
import { BookTile, navigate, toast, ShelfView, ViewToggle } from '../ui.js';

const TABS = [['reading', 'Reading'], ['finished', 'Finished'], ['archived', 'Archived']];
const asEntry = (b) => ({ ...b, kind: 'book', authors: [b.authors].filter(Boolean), thumbUrl: b.coverUrl, percent: b.progress.percent, finished: !!b.finishedAt, opened: true });

/** Books you've opened: reading, finished and archived. Archiving hides a book from Home without losing notes or stats. */
export function BooksPage() {
  const [tab, setTab] = useState(new URLSearchParams(location.search).get('tab') || 'reading');
  const [books, setBooks] = useState(null);
  const [view, setViewState] = useState(prefs().libraryView || 'grid');
  const setView = (v) => { setPrefs({ libraryView: v }); setViewState(v); };
  const load = () => { setBooks(null); get(`/api/books?status=${tab}`).then(setBooks).catch(() => setBooks([])); };
  useEffect(load, [tab]);
  const act = async (b, what) => {
    if (what === 'archive') { await post(`/api/books/${b.id}/archive`, { archived: true }); toast(`Archived “${b.title}”`); }
    if (what === 'unarchive') { await post(`/api/books/${b.id}/archive`, { archived: false }); toast('Moved back to your books'); }
    if (what === 'finished') { await post(`/api/books/${b.id}/finished`, { finished: !b.finishedAt }); toast(b.finishedAt ? 'Marked as unread' : 'Marked as finished'); }
    if (what === 'download') { await del(`/api/books/${b.id}/file`); toast('Removed the downloaded copy'); }
    load();
  };
  return html`<div>
    <div class="lib-head"><h1 class="page-title grow">My books</h1>${books?.length > 0 && html`<${ViewToggle} value=${view} onChange=${setView} />`}</div>
    <div class="tabs">${TABS.map(([k, l]) => html`<button class=${'chip' + (tab === k ? ' on' : '')} onClick=${() => { setTab(k); history.replaceState({}, '', `/books?tab=${k}`); }}>${l}</button>`)}</div>
    ${tab === 'archived' && html`<p class="muted" style="margin:6px 0 0;font-size:14px">Archived books are hidden from Home and Keep reading. Their highlights, notes and stats are kept.</p>`}
    <div style="height:20px"></div>
    ${!books ? html`<div class="grid">${Array.from({ length: 8 }, () => html`<div class="cover skeleton"></div>`)}</div>`
      : !books.length ? html`<div class="empty">${tab === 'archived' ? 'Nothing archived.' : tab === 'finished' ? 'No finished books yet.' : 'Nothing in progress. Pick something from your libraries.'}</div>`
      : view === 'shelf' ? html`<${ShelfView} entries=${books.map(asEntry)} onOpen=${b => navigate(`/read/${b.id}`)} leanNew=${false} />`
      : html`<div class="grid">${books.map(b => html`<div>
          <${BookTile} entry=${asEntry(b)} onOpen=${() => navigate(`/read/${b.id}`)} />
          <div class="book-actions">
            ${tab === 'archived' ? html`<button class="btn" onClick=${() => act(b, 'unarchive')}>Unarchive</button>` : html`<button class="btn" onClick=${() => act(b, 'archive')}>Archive</button>`}
            ${tab !== 'archived' && html`<button class="btn" onClick=${() => act(b, 'finished')}>${b.finishedAt ? 'Unfinish' : 'Finished'}</button>`}
            ${b.downloaded && b.source !== 'audiobookshelf' && html`<button class="btn ghost" title="Remove the downloaded copy from the server cache" onClick=${() => act(b, 'download')}>${Icon.trash({ size: 15 })}</button>`}
          </div></div>`)}</div>`}
  </div>`;
}
