import { useEffect, useRef } from '/vendor/preact-htm.mjs';
import { localDay } from '../api.js';

/** Tracks active reading time. Counts a second only when the tab is visible and the reader was active in the last 3 minutes (or audio is playing). */
export function useSession(bookId, mode = 'read') {
  const s = useRef(null);
  if (!s.current) s.current = { id: crypto.randomUUID(), day: localDay(), startedAt: Date.now(), seconds: 0, pages: 0, percentStart: null, percentEnd: 0, lastActive: Date.now(), playing: false, sent: 0 };
  useEffect(() => {
    const st = s.current;
    const send = (beacon) => {
      if (st.seconds < 10 || st.seconds === st.sent) return;
      st.sent = st.seconds;
      const body = JSON.stringify({ id: st.id, bookId, day: st.day, startedAt: st.startedAt, seconds: st.seconds, pages: st.pages, percentStart: st.percentStart ?? st.percentEnd, percentEnd: st.percentEnd, mode });
      if (beacon && navigator.sendBeacon) navigator.sendBeacon('/api/sessions', new Blob([body], { type: 'application/json' }));
      else fetch('/api/sessions', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body, keepalive: true }).catch(() => {});
    };
    const tick = setInterval(() => {
      if (document.visibilityState === 'visible' && (st.playing || Date.now() - st.lastActive < 180000)) st.seconds++;
      if (st.seconds && st.seconds % 30 === 0) send();
    }, 1000);
    const active = () => { st.lastActive = Date.now(); };
    const hide = () => document.visibilityState === 'hidden' && send(true);
    addEventListener('pointerdown', active); addEventListener('keydown', active); addEventListener('wheel', active, { passive: true });
    document.addEventListener('visibilitychange', hide); addEventListener('pagehide', hide);
    return () => { clearInterval(tick); send(true); removeEventListener('pointerdown', active); removeEventListener('keydown', active); removeEventListener('wheel', active); document.removeEventListener('visibilitychange', hide); removeEventListener('pagehide', hide); };
  }, [bookId]);
  return {
    progress(percent) { const st = s.current; if (st.percentStart == null) st.percentStart = percent; st.percentEnd = percent; st.lastActive = Date.now(); },
    page() { s.current.pages++; s.current.lastActive = Date.now(); },
    playing(v) { s.current.playing = v; s.current.lastActive = Date.now(); },
  };
}

/** Keep the screen awake while the reader is open (where supported). */
export function useWakeLock(enabled) {
  useEffect(() => {
    if (!enabled || !navigator.wakeLock) return;
    let lock = null; let dead = false;
    const get = async () => { try { if (document.visibilityState === 'visible') lock = await navigator.wakeLock.request('screen'); } catch {} };
    get(); const v = () => !dead && get();
    document.addEventListener('visibilitychange', v);
    return () => { dead = true; document.removeEventListener('visibilitychange', v); lock?.release().catch(() => {}); };
  }, [enabled]);
}
