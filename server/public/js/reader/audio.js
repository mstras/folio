import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { get, put } from '../api.js';
import { Icon } from '../icons.js';
import { Cover } from '../ui.js';
import { useSession } from './session.js';
import { exitReader } from './common.js';

const fmt = (s) => { s = Math.max(0, Math.floor(s || 0)); const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = s % 60; return (h ? `${h}:${String(m).padStart(2, '0')}` : `${m}`) + `:${String(x).padStart(2, '0')}`; };

/** Audiobook player. Plays one file or a list of tracks (Audiobookshelf) as one continuous timeline. */
export function AudioPlayer({ book }) {
  const a = useRef(); const R = useRef({ track: 0, pendingSeek: null });
  const [tracks, setTracks] = useState(null);
  const [t, setT] = useState(0); const [d, setD] = useState(0); const [playing, setPlaying] = useState(false);
  const [rate, setRate] = useState(Number(localStorage.getItem('folio.audioRate')) || 1); const [sleep, setSleep] = useState(null); const [err, setErr] = useState('');
  const [loading, setLoading] = useState(true);
  const session = useSession(book.id, 'listen');
  const total = () => (tracks || []).reduce((n, x) => n + (x.duration || 0), 0) || a.current?.duration || 0;
  const globalTime = () => (tracks?.[R.current.track]?.startOffset || 0) + (a.current?.currentTime || 0);
  const save = () => { const dur = total(); if (!dur) return; const g = globalTime(); put(`/api/books/${book.id}/progress`, { locator: String(g), percent: g / dur, duration: dur }).catch(() => {}); session.progress(g / dur); };

  function load(index, offset, autoplay) {
    const tr = tracks[index]; if (!tr) return;
    R.current.track = index; R.current.pendingSeek = offset;
    a.current.src = tr.url; a.current.playbackRate = rate;
    if (autoplay) a.current.play().catch(e => setErr(e.message));
  }
  function seekGlobal(g, autoplay = !a.current.paused) {
    const i = Math.max(0, tracks.findLastIndex(x => x.startOffset <= g));
    if (i === R.current.track && a.current.src) { a.current.currentTime = g - tracks[i].startOffset; setT(g); return; }
    load(i, g - tracks[i].startOffset, autoplay); setT(g);
  }

  useEffect(() => { get(`/api/books/${book.id}/tracks`).then(r => setTracks(r.tracks)).catch(e => { setErr(e.message); setLoading(false); }); }, []);
  useEffect(() => {
    if (!tracks) return;
    const start = Math.max(0, (parseFloat(book.progress.locator) || 0) - 5);
    const i = Math.max(0, tracks.findLastIndex(x => x.startOffset <= start));
    load(i, start - (tracks[i].startOffset || 0), false);
    const iv = setInterval(() => { if (!a.current.paused) save(); }, 15000);
    if ('mediaSession' in navigator) {
      navigator.mediaSession.metadata = new MediaMetadata({ title: book.title, artist: book.authors, artwork: book.coverUrl ? [{ src: book.coverUrl, sizes: '512x512' }] : [] });
      navigator.mediaSession.setActionHandler('seekbackward', () => seekGlobal(Math.max(0, globalTime() - 30)));
      navigator.mediaSession.setActionHandler('seekforward', () => seekGlobal(globalTime() + 30));
    }
    return () => { clearInterval(iv); save(); };
  }, [tracks]);
  useEffect(() => { if (a.current) a.current.playbackRate = rate; localStorage.setItem('folio.audioRate', rate); }, [rate]);
  useEffect(() => { if (!sleep) return; const id = setTimeout(() => { a.current.pause(); setSleep(null); }, sleep * 60000); return () => clearTimeout(id); }, [sleep]);

  const onMeta = () => {
    setLoading(false);
    if (R.current.pendingSeek != null) { a.current.currentTime = Math.max(0, R.current.pendingSeek); R.current.pendingSeek = null; }
    setD(total());
  };
  const onEnded = () => { if (R.current.track < tracks.length - 1) load(R.current.track + 1, 0, true); else { setPlaying(false); save(); } };
  const toggle = () => (a.current.paused ? a.current.play().catch(e => setErr(e.message)) : a.current.pause());
  const tr = tracks?.[R.current.track];
  return html`<div class="reader chrome" data-rt="night">
    <div class="r-bar top"><button class="icon-btn" onClick=${exitReader}>${Icon.back()}</button><div class="r-title"><b>${book.title}</b><small>${book.authors}</small></div><span style="width:40px"></span></div>
    <div class="audio"><div class="inner">
      <${Cover} src=${book.coverUrl} title=${book.title} author=${book.authors} />
      <div><h1>${book.title}</h1><div class="muted" style="margin-top:4px">${book.authors}${tracks?.length > 1 ? ` · Part ${R.current.track + 1} of ${tracks.length}` : ''}</div></div>
      ${err && html`<div class="error">${err}</div>`}
      <input type="range" min="0" max=${d || 0} step="1" value=${t} onInput=${e => seekGlobal(Number(e.target.value))} />
      <div class="row" style="width:100%;justify-content:space-between;font-size:13px;color:var(--muted);margin-top:-12px"><span>${fmt(t)}</span><span>-${fmt(d - t)}</span></div>
      <div class="ctrls">
        <button class="icon-btn" onClick=${() => seekGlobal(Math.max(0, globalTime() - 30))} title="Back 30s">${Icon.rewind()}</button>
        <button class="big" onClick=${toggle} aria-label=${playing ? 'Pause' : 'Play'}>${loading ? html`<span class="spin" style="width:28px;height:28px"></span>` : playing ? Icon.pause({ size: 30 }) : Icon.play({ size: 30 })}</button>
        <button class="icon-btn" onClick=${() => seekGlobal(globalTime() + 30)} title="Forward 30s">${Icon.forward()}</button>
      </div>
      <div class="row">
        <select class="input" style="width:auto;height:38px" value=${rate} onChange=${e => setRate(Number(e.target.value))}>${[0.8, 1, 1.1, 1.2, 1.3, 1.5, 1.75, 2].map(r => html`<option value=${r}>${r}× speed</option>`)}</select>
        <select class="input" style="width:auto;height:38px" value=${sleep || ''} onChange=${e => setSleep(Number(e.target.value) || null)}><option value="">Sleep timer off</option>${[10, 15, 30, 45, 60, 90].map(m => html`<option value=${m}>Sleep in ${m} min</option>`)}</select>
      </div>
      ${book.source === 'audiobookshelf' && html`<div class="faint" style="font-size:12.5px">Progress syncs with Audiobookshelf.</div>`}
    </div></div>
    <audio ref=${a} preload="metadata" onLoadedMetadata=${onMeta} onEnded=${onEnded}
      onTimeUpdate=${() => setT(globalTime())} onPlay=${() => { setPlaying(true); session.playing(true); }} onPause=${() => { setPlaying(false); session.playing(false); save(); }}
      onError=${() => { setLoading(false); setErr('This audio could not be played in your browser.'); }} />
  </div>`;
}
