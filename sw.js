// FRD Lab Hub service worker: offline copy of the app files, and notifications.
// Lab data is never stored here: requests to other sites (Supabase, Crossref) are not touched.
const CACHE = 'frd-1';
const FIXED = /\/(fonts|icons|vendor)\//;   // files that do not change under the same name; if one does, raise the number in CACHE

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k.startsWith('frd-') && k !== CACHE) await caches.delete(k);
  await self.clients.claim();
})()));

self.addEventListener('fetch', e => {
  const r = e.request, u = new URL(r.url);
  if (r.method !== 'GET' || u.origin !== location.origin || !u.href.startsWith(self.registration.scope) || u.pathname.includes('/download/')) return;
  const scope = self.registration.scope;
  e.respondWith((async () => {
    const c = await caches.open(CACHE);
    // The app is one page: store it once, whatever comes after ? or #.
    const page = r.mode === 'navigate' && [scope, scope + 'index.html'].includes(u.origin + u.pathname);
    const key = page ? scope : r;
    if (r.mode !== 'navigate' && FIXED.test(u.pathname)) { const hit = await c.match(key); if (hit) return hit; }
    try {
      const res = await fetch(r);
      if (res.ok && res.type === 'basic') {
        const copy = res.clone();
        e.waitUntil((async () => {
          // Keep one copy of each file: drop older ?v= versions of the same path.
          if (u.search && r.mode !== 'navigate') for (const k of await c.keys()) { const o = new URL(k.url); if (o.pathname === u.pathname && o.search !== u.search) await c.delete(k); }
          await c.put(key, copy);
        })().catch(() => {}));
      }
      return res;
    } catch (err) {
      const hit = await c.match(key);
      if (hit) return hit;
      throw err;
    }
  })());
});

self.addEventListener('push', e => {
  let d = {};
  try { d = e.data.json(); } catch { /* shown with the default text */ }
  e.waitUntil(self.registration.showNotification(String(d.title || 'FRD Lab'), {
    body: String(d.body || 'There is something new in the lab.'),
    icon: 'icons/icon-192.png', badge: 'icons/badge-96.png',
    tag: d.tag ? String(d.tag) : undefined,
    data: { url: String(d.url || '') },
  }));
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  // Only sections of this app can be opened, whatever the message says.
  const hash = /^#[a-z]+$/.test(e.notification.data?.url) ? e.notification.data.url : '#notifications';
  const to = self.registration.scope + hash;
  e.waitUntil((async () => {
    const open = (await self.clients.matchAll({ type: 'window', includeUncontrolled: true })).filter(w => w.url.startsWith(self.registration.scope));
    // Prefer a window that is already on screen; do not reload one, so nothing half-typed is lost.
    const w = open.find(x => x.visibilityState === 'visible') || open[0];
    if (!w) return self.clients.openWindow(to);
    w.postMessage({ go: hash });
    return w.focus();
  })());
});
