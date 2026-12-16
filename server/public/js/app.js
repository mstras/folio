import { html, render, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get, post, prefs } from './api.js';
import { Icon } from './icons.js';
import { useRoute, Link, Toaster } from './ui.js';
import { useSources } from './store.js';
import { Home } from './pages/home.js';
import { Library, RecentPage, SearchPage } from './pages/library.js';
import { Stats } from './pages/stats.js';
import { BooksPage } from './pages/books.js';
import { Settings } from './pages/settings.js';
import { Reader } from './reader/reader.js';

function applyAppTheme() {
  const t = prefs().appTheme;
  const dark = t === 'dark' || (t === 'system' && matchMedia('(prefers-color-scheme: dark)').matches);
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  document.querySelector('meta[name=theme-color]')?.setAttribute('content', dark ? '#0e0f11' : '#f5f1e9');
}
applyAppTheme();
addEventListener('folio:prefs', applyAppTheme);
matchMedia('(prefers-color-scheme: dark)').addEventListener('change', applyAppTheme);

const NAV = [
  { to: '/', label: 'Home', icon: Icon.home, match: p => p === '/' },
  { to: '/library', label: 'Library', icon: Icon.library, match: p => p.startsWith('/library') || p.startsWith('/recent') || p.startsWith('/search') },
  { to: '/books', label: 'My books', icon: Icon.bookmark, match: p => p.startsWith('/books') },
  { to: '/stats', label: 'Stats', icon: Icon.stats, match: p => p.startsWith('/stats') },
  { to: '/settings', label: 'Settings', icon: Icon.settings, match: p => p.startsWith('/settings') },
];

function Shell({ path, children }) {
  const sources = useSources();
  return html`<div class="shell">
    <aside class="side">
      <div class="brand">${Icon.logo({ size: 30 })} Folio</div>
      ${NAV.map(n => html`<${Link} to=${n.to} class=${'nav-item' + (n.match(path) ? ' on' : '')}>${n.icon()} ${n.label}<//>`)}
      ${sources?.length > 0 && html`<div class="side-sub">Libraries</div>
        ${sources.map(s => html`<${Link} to=${`/library/${s.id}`} class=${'nav-item lib-link' + (path === `/library/${s.id}` ? ' on' : '')}><span class="lib-dot" style=${s.color ? { background: s.color } : null}></span>${s.name}<//>`)}`}
    </aside>
    <main class="main">${children}</main>
    <nav class="tabbar">${NAV.map(n => html`<${Link} to=${n.to} class=${n.match(path) ? 'on' : ''}>${n.icon({ size: 22 })}<span>${n.label}</span><//>`)}</nav>
  </div>`;
}

function Login({ onDone }) {
  const [pw, setPw] = useState(''); const [err, setErr] = useState('');
  const submit = async (e) => { e.preventDefault(); try { await post('/api/login', { password: pw }); onDone(); } catch (x) { setErr(x.message); } };
  return html`<div class="login"><form onSubmit=${submit}>
    <div style="display:grid;place-items:center">${Icon.logo({ size: 64 })}</div>
    <h1 class="page-title">Folio</h1><p class="muted" style="margin:0 0 8px">Your library, beautifully.</p>
    <input class="input" type="password" placeholder="Password" value=${pw} onInput=${e => setPw(e.target.value)} autofocus />
    ${err && html`<div class="error">${err}</div>`}
    <button class="btn primary">Sign in</button>
  </form></div>`;
}

function App() {
  const { path, query } = useRoute();
  const [auth, setAuth] = useState(null);
  const check = () => get('/api/auth').then(setAuth).catch(() => setAuth({ ok: true }));
  useEffect(() => { check(); const f = () => setAuth({ required: true, ok: false }); addEventListener('folio:auth', f); return () => removeEventListener('folio:auth', f); }, []);
  if (!auth) return null;
  if (!auth.ok) return html`<${Login} onDone=${check} />`;

  const readMatch = path.match(/^\/read\/([\w-]+)/);
  if (readMatch) return html`<${Reader} key=${readMatch[1]} bookId=${readMatch[1]} /><${Toaster} />`;
  const lib = path.match(/^\/library\/(\d+)/);
  let page;
  if (path === '/') page = html`<${Home} />`;
  else if (lib) page = html`<${Library} key=${lib[1]} sourceId=${Number(lib[1])} url=${query.get('url')} />`;
  else if (path.startsWith('/library')) page = html`<${Library} />`;
  else if (path.startsWith('/recent')) page = html`<${RecentPage} />`;
  else if (path.startsWith('/search')) page = html`<${SearchPage} q=${query.get('q') || ''} />`;
  else if (path.startsWith('/books')) page = html`<${BooksPage} />`;
  else if (path.startsWith('/stats')) page = html`<${Stats} />`;
  else if (path.startsWith('/settings')) page = html`<${Settings} />`;
  else page = html`<div class="empty">Page not found. <${Link} to="/">Go home<//></div>`;
  return html`<${Shell} path=${path}>${page}<//><${Toaster} />`;
}

render(html`<${App} />`, document.getElementById('app'));
if ('serviceWorker' in navigator) navigator.serviceWorker.register('/sw.js').catch(() => {});
