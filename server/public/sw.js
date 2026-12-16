// Folio service worker: app shell network-first, books/covers/fonts cache-first (offline reading).
const SHELL = 'folio-shell-v3', BOOKS = 'folio-books-v1', ASSETS = 'folio-assets-v2';
self.addEventListener('install', e => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (![SHELL, BOOKS, ASSETS].includes(k)) await caches.delete(k);
  await self.clients.claim();
})()));
self.addEventListener('fetch', e => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.origin !== location.origin) return;
  if (/^\/api\/books\/[\w-]+\/file$/.test(url.pathname) && !e.request.headers.has('range')) return e.respondWith(cacheFirst(e.request, BOOKS));
  if (url.pathname.startsWith('/api/img') || url.pathname.startsWith('/fonts/') || url.pathname.startsWith('/vendor/')) return e.respondWith(cacheFirst(e.request, ASSETS));
  if (url.pathname.startsWith('/api/')) return;
  e.respondWith(networkFirst(e.request));
});
async function cacheFirst(req, name) {
  const c = await caches.open(name); const hit = await c.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok && res.status === 200) c.put(req, res.clone());
  return res;
}
async function networkFirst(req) {
  const c = await caches.open(SHELL);
  try { const res = await fetch(req); if (res.ok) c.put(req, res.clone()); return res; }
  catch { return (await c.match(req)) || (await c.match('/')) || Response.error(); }
}
