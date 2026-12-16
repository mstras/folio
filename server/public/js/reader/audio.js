import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { put } from '../api.js';
import { Icon } from '../icons.js';
import { Cover } from '../ui.js';
import { useSession } from './session.js';
import { exitReader } from './common.js';

const fmt = (s) => { s = Math.max(0, Math.floor(s || 0)); const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = s % 60; return (h ? `${h}:${String(m).padStart(2, '0')}` : `${m}`) + `:${String(x).padStart(2, '0')}`; };

export function AudioPlayer({ book }) {
  const a = useRef(); const [t, setT] = useState(0); const [d, setD] = useState(0); const [playing, setPlaying] = useState(false);
  const [rate, setRate] = useState(Number(localStorage.getItem('folio.audioRate')) || 1); const [sleep, setSleep] = useState(null); const [err, setErr] = useState('');
  const [loading, setLoading] = useState(true);
  const session = useSession(book.id, 'listen');
  const save = () => { const el = a.current; if (!el?.duration) return; put(`/api/books/${book.id}/progress`, { locator: String(el.currentTime), percent: el.currentTime / el.duration }).catch(() => {}); };

  useEffect(() => {
    const el = a.current; el.playbackRate = rate;
    const start = parseFloat(book.progress.locator) || 0;
    const meta = () => { setD(el.duration); setLoading(false); if (start && start < el.duration - 5) el.currentTime = Math.max(0, start - 5); };
    el.addEventListener('loadedmetadata', meta);
    const iv = setInterval(() => { if (!el.paused) { save(); } }, 15000);
    if ('mediaSession' in navigator) {
      navigator.mediaSession.metadata = new MediaMetadata({ title: book.title, artist: book.authors, artwork: book.coverUrl ? [{ src: book.coverUrl, sizes: '512x512' }] : [] });
      navigator.mediaSession.setActionHandler('seekbackward', () => (el.currentTime -= 30));
      navigator.mediaSession.setActionHandler('seekforward', () => (el.currentTime += 30));
    }
    return () => { clearInterval(iv); save(); el.removeEventListener('loadedmetadata', meta); };
  }, []);
  useEffect(() => { a.current.playbackRate = rate; localStorage.setItem('folio.audioRate', rate); }, [rate]);
  useEffect(() => { if (!sleep) return; const id = setTimeout(() => { a.current.pause(); setSleep(null); }, sleep * 60000); return () => clearTimeout(id); }, [sleep]);

  const toggle = () => (a.current.paused ? a.current.play().catch(e => setErr(e.message)) : a.current.pause());
  return html`<div class="reader chrome" data-rt="night">
    <div class="r-bar top"><button class="icon-btn" onClick=${exitReader}>${Icon.back()}</button><div class="r-title"><b>${book.title}</b><small>${book.authors}</small></div><span style="width:40px"></span></div>
    <div class="audio"><div class="inner">
      <${Cover} src=${book.coverUrl} title=${book.title} author=${book.authors} />
      <div><h1>${book.title}</h1><div class="muted" style="margin-top:4px">${book.authors}</div></div>
      ${err && html`<div class="error">${err}</div>`}
      <input type="range" min="0" max=${d || 0} step="1" value=${t} onInput=${e => (a.current.currentTime = Number(e.target.value))} />
      <div class="row" style="width:100%;justify-content:space-between;font-size:13px;color:var(--muted);margin-top:-12px"><span>${fmt(t)}</span><span>-${fmt(d - t)}</span></div>
      <div class="ctrls">
        <button class="icon-btn" onClick=${() => (a.current.currentTime -= 30)} title="Back 30s">${Icon.rewind()}</button>
        <button class="big" onClick=${toggle} aria-label=${playing ? 'Pause' : 'Play'}>${loading ? html`<span class="spin"></span>` : playing ? Icon.pause({ size: 30 }) : Icon.play({ size: 30 })}</button>
        <button class="icon-btn" onClick=${() => (a.current.currentTime += 30)} title="Forward 30s">${Icon.forward()}</button>
      </div>
      <div class="row">
        <select class="input" style="width:auto;height:38px" value=${rate} onChange=${e => setRate(Number(e.target.value))}>${[0.8, 1, 1.1, 1.2, 1.3, 1.5, 1.75, 2].map(r => html`<option value=${r}>${r}× speed</option>`)}</select>
        <select class="input" style="width:auto;height:38px" value=${sleep || ''} onChange=${e => setSleep(Number(e.target.value) || null)}><option value="">Sleep timer off</option>${[10, 15, 30, 45, 60, 90].map(m => html`<option value=${m}>Sleep in ${m} min</option>`)}</select>
      </div>
      ${loading && html`<div class="faint" style="font-size:13px">Preparing audio — large audiobooks take a moment the first time.</div>`}
    </div></div>
    <audio ref=${a} src=${`/api/books/${book.id}/file`} preload="metadata"
      onTimeUpdate=${e => setT(e.target.currentTime)} onPlay=${() => { setPlaying(true); session.playing(true); }} onPause=${() => { setPlaying(false); session.playing(false); save(); }}
      onError=${() => { setLoading(false); setErr('This audio file could not be played in your browser.'); }} />
  </div>`;
}
