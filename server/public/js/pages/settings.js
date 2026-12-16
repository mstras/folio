import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get, post, put, del, prefs, setPrefs } from '../api.js';
import { Icon } from '../icons.js';
import { toast } from '../ui.js';
import { loadSources, useSources } from '../store.js';

const TYPES = [
  { v: 'calibre-web', label: 'Calibre-Web', hint: 'https://books.example.com/opds — use your Calibre-Web username & password' },
  { v: 'calibre', label: 'Calibre Content Server', hint: 'http://host:8080/opds' },
  { v: 'komga', label: 'Komga', hint: 'https://komga.example.com/opds/v1.2/catalog — username & password (or API key as password)' },
  { v: 'kavita', label: 'Kavita', hint: 'Copy the OPDS URL from Kavita → Settings → Account (it includes your API key). No password needed.' },
  { v: 'audiobookshelf', label: 'Audiobookshelf', hint: 'Your server address, e.g. https://abs.example.com. Use an API token from Audiobookshelf → Settings → Users → your user.' },
  { v: 'generic', label: 'Other OPDS', hint: 'Any OPDS 1.x or 2.0 catalog' },
];
const blank = { name: '', type: 'calibre-web', url: '', username: '', password: '', recentUrl: '', color: '' };

function SourceForm({ initial, onDone }) {
  const [f, setF] = useState(initial ? { ...initial, password: initial.hasPassword ? '••••••' : '' } : blank);
  const [test, setTest] = useState(null); const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  const hint = TYPES.find(t => t.v === f.type)?.hint;
  const doTest = async () => { setBusy(true); setTest(null); try { setTest(await post('/api/sources/test', f)); } catch (e) { setTest({ error: e.message }); } setBusy(false); };
  const save = async () => {
    setBusy(true);
    try { if (initial?.id) await put(`/api/sources/${initial.id}`, f); else await post('/api/sources', f); await loadSources(true); toast('Library saved'); onDone(); }
    catch (e) { setTest({ error: e.message }); } setBusy(false);
  };
  return html`<div class="card" style="padding:20px;margin-top:14px;background:var(--bg-2)">
    <div class="form-grid" style="margin-top:0">
      <label class="field"><span>Name</span><input class="input" value=${f.name} onInput=${set('name')} placeholder="Home library" /></label>
      <label class="field"><span>Server type</span><select class="input" value=${f.type} onChange=${set('type')}>${TYPES.map(t => html`<option value=${t.v}>${t.label}</option>`)}</select></label>
    </div>
    <label class="field" style="margin-top:14px"><span>${f.type === 'audiobookshelf' ? 'Server URL' : 'OPDS URL'}</span><input class="input" value=${f.url} onInput=${set('url')} placeholder="https://…" autocomplete="off" /></label>
    <div class="faint" style="font-size:12.5px;margin-top:6px">${hint}</div>
    ${f.type === 'audiobookshelf' && html`<label class="field" style="margin-top:14px"><span>API token</span><input class="input" type="password" value=${f.password} onInput=${set('password')} autocomplete="new-password" /></label>`}
    ${f.type !== 'kavita' && f.type !== 'audiobookshelf' && html`<div class="form-grid">
      <label class="field"><span>Username</span><input class="input" value=${f.username} onInput=${set('username')} autocomplete="off" /></label>
      <label class="field"><span>${f.type === 'komga' ? 'Password or API key' : 'Password'}</span><input class="input" type="password" value=${f.password} onInput=${set('password')} autocomplete="new-password" /></label>
    </div>`}
    <details style="margin-top:14px"><summary class="muted" style="cursor:pointer;font-size:13px">Advanced</summary>
      <div class="form-grid">
        <label class="field"><span>“Recently added” feed URL (optional)</span><input class="input" value=${f.recentUrl} onInput=${set('recentUrl')} placeholder="Auto-detected" /></label>
        <label class="field"><span>Accent colour</span><input class="input" type="color" value=${f.color || '#eaa53c'} onInput=${set('color')} style="padding:4px" /></label>
      </div>
    </details>
    ${test && (test.error ? html`<div class="error" style="margin-top:14px">${test.error}</div>`
      : html`<div style="margin-top:14px;padding:12px 14px;border-radius:12px;background:rgba(116,198,157,.1);color:var(--good);font-size:14px">
        Connected to “${test.title || 'catalog'}” · ${test.entries} entries · Recently added: ${test.recentUrl ? 'found' : 'not found'} · Search: ${test.search ? 'yes' : 'no'}</div>`)}
    <div class="row" style="margin-top:16px;justify-content:flex-end">
      <button class="btn ghost" onClick=${onDone}>Cancel</button>
      <button class="btn" onClick=${doTest} disabled=${busy || !f.url}>Test</button>
      <button class="btn primary" onClick=${save} disabled=${busy || !f.url}>Save</button>
    </div>
  </div>`;
}

export function Settings() {
  const sources = useSources();
  const [editing, setEditing] = useState(null);
  const [s, setS] = useState(null);
  const [p, setP] = useState(prefs());
  const [version, setVersion] = useState('');
  useEffect(() => { get('/api/settings').then(setS); get('/api/auth').then(a => setVersion(a.version)).catch(() => {}); }, []);
  const save = async (patch) => { const n = await put('/api/settings', patch); setS(n); toast('Saved'); };
  const ai = s?.ai || {};
  const setAi = (k) => (e) => setS({ ...s, ai: { ...ai, [k]: e.target.value } });
  const remove = async (src) => { if (!confirm(`Remove “${src.name}” from Folio? Your reading progress is kept.`)) return; await del(`/api/sources/${src.id}`); loadSources(true); };

  return html`<div>
    <h1 class="page-title">Settings</h1>
    <div class="settings">
      <section class="card">
        <div class="row"><div class="grow"><h2>Libraries</h2><div class="muted" style="font-size:14px">OPDS catalogs from Calibre-Web, Komga, Kavita and more</div></div>
          ${editing === null && html`<button class="btn sm primary" onClick=${() => setEditing('new')}>${Icon.plus()} Add library</button>`}</div>
        ${editing === 'new' && html`<${SourceForm} onDone=${() => setEditing(null)} />`}
        <div style="margin-top:10px">${(sources || []).map(src => editing === src.id ? html`<${SourceForm} initial=${src} onDone=${() => setEditing(null)} />` : html`<div class="src-row">
          <span class="lib-dot" style=${{ width: 10, height: 10, borderRadius: 3, background: src.color || 'var(--accent)' }}></span>
          <div class="grow"><div style="font-weight:600">${src.name}</div><div class="faint" style="font-size:12.5px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${src.url}</div>${src.error && html`<div style="color:var(--danger);font-size:12.5px">${src.error}</div>`}</div>
          <button class="btn sm" onClick=${() => setEditing(src.id)}>Edit</button><button class="icon-btn" title="Remove" onClick=${() => remove(src)}>${Icon.trash()}</button></div>`)}</div>
      </section>

      <section class="card">
        <h2>Appearance</h2>
        <div class="row wrap" style="margin-top:14px;gap:16px"><span class="grow muted">App theme</span>
          <div class="seg">${[['dark', 'Dark'], ['light', 'Light'], ['system', 'System']].map(([v, l]) => html`<button class=${p.appTheme === v ? 'on' : ''} onClick=${() => setP(setPrefs({ appTheme: v }))}>${l}</button>`)}</div></div>
        <div class="muted" style="font-size:13px;margin-top:10px">Reader themes, fonts and layout live in the Aa menu while reading.</div>
      </section>

      ${s && html`<section class="card">
        <h2>Goals</h2>
        <div class="form-grid">
          <label class="field"><span>Daily reading goal (minutes)</span><input class="input" type="number" min="1" value=${s.dailyGoalMinutes} onChange=${e => save({ dailyGoalMinutes: e.target.value })} /></label>
          <label class="field"><span>Books per year</span><input class="input" type="number" min="1" value=${s.yearlyGoalBooks} onChange=${e => save({ yearlyGoalBooks: e.target.value })} /></label>
        </div>
      </section>

      <section class="card">
        <div class="row"><div class="grow"><h2>Story so far</h2><div class="muted" style="font-size:14px">When you open a book you're partway through, Folio can recap everything up to your page — never beyond it.</div></div>
          <span class="chip" style=${s.aiReady ? { color: 'var(--good)' } : null}>${s.aiReady ? 'Ready' : 'Not set up'}</span></div>
        <div class="form-grid">
          <label class="field"><span>When I open a book</span><select class="input" value=${s.recapMode} onChange=${e => save({ recapMode: e.target.value })}>
            <option value="ask">Ask me</option><option value="auto">Show it automatically</option><option value="off">Never</option></select></label>
          <label class="field"><span>Only after a break of (hours)</span><input class="input" type="number" min="0" step="1" value=${s.recapMinBreakHours} onChange=${e => save({ recapMinBreakHours: e.target.value })} /></label>
        </div>
        <div class="form-grid">
          <label class="field"><span>AI provider</span><select class="input" value=${ai.provider} onChange=${setAi('provider')}>
            <option value="">None</option><option value="gemini">Google Gemini</option><option value="ollama">Ollama (self-hosted)</option><option value="openai">OpenAI-compatible</option></select></label>
          ${ai.provider === 'gemini' && html`<label class="field"><span>Model</span><input class="input" value=${ai.geminiModel} onInput=${setAi('geminiModel')} /></label>`}
          ${ai.provider === 'ollama' && html`<label class="field"><span>Model</span><input class="input" value=${ai.ollamaModel} onInput=${setAi('ollamaModel')} /></label>`}
          ${ai.provider === 'openai' && html`<label class="field"><span>Model</span><input class="input" value=${ai.openaiModel} onInput=${setAi('openaiModel')} /></label>`}
        </div>
        ${ai.provider === 'gemini' && html`<label class="field" style="margin-top:14px"><span>Gemini API key</span><input class="input" type="password" value=${ai.geminiKey} onInput=${setAi('geminiKey')} placeholder="From aistudio.google.com" /></label>`}
        ${ai.provider === 'ollama' && html`<label class="field" style="margin-top:14px"><span>Ollama URL</span><input class="input" value=${ai.ollamaUrl} onInput=${setAi('ollamaUrl')} placeholder="http://ollama:11434" /></label>
          <div class="faint" style="font-size:12.5px;margin-top:6px">CPU-only Ollama works but long books take a while the first time; summaries are cached so later recaps are quick.</div>`}
        ${ai.provider === 'openai' && html`<div class="form-grid"><label class="field"><span>Base URL</span><input class="input" value=${ai.openaiBase} onInput=${setAi('openaiBase')} /></label>
          <label class="field"><span>API key</span><input class="input" type="password" value=${ai.openaiKey} onInput=${setAi('openaiKey')} /></label></div>`}
        <div class="row" style="justify-content:flex-end;margin-top:16px"><button class="btn primary sm" onClick=${() => save({ ai })}>Save AI settings</button></div>
      </section>`}

      <section class="card"><h2>Account</h2><div class="row" style="margin-top:12px"><span class="grow muted">Signed in on this device</span><button class="btn sm" onClick=${async () => { await post('/api/logout'); location.reload(); }}>Sign out</button></div></section>
      <div class="faint" style="font-size:12.5px;text-align:center">Folio ${version}</div>
    </div>
  </div>`;
}
