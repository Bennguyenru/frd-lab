// What the iPhone and Android apps add to the web app: reminders kept by the phone, the share sheet,
// the status bar and the back button. Bundled into www/native.js by build-web.mjs; app.js uses it as window.FRDNative.
import { Capacitor, CapacitorHttp, SystemBars, SystemBarsStyle } from '@capacitor/core';
import { App } from '@capacitor/app';
import { LocalNotifications } from '@capacitor/local-notifications';
import { Filesystem, Directory, Encoding } from '@capacitor/filesystem';
import { Share } from '@capacitor/share';
import { SplashScreen } from '@capacitor/splash-screen';

const SITE = 'https://bennguyenru.github.io/frd-lab/';
const android = Capacitor.getPlatform() === 'android';
const dark = matchMedia('(prefers-color-scheme: dark)');
let band = false, last = '', queue = Promise.resolve();

const paint = () => { SystemBars.setStyle({ style: band || dark.matches ? SystemBarsStyle.Dark : SystemBarsStyle.Light }).catch(() => {}); };
dark.addEventListener('change', paint);
paint();
if (android) LocalNotifications.createChannel({ id: 'reminders', name: 'Reminders', description: 'Meetings, deadlines and the weekly report', importance: 4 }).catch(() => {});

// The launch image stays until the sign-in page or the app shows (five seconds at most, see capacitor.config.json).
document.addEventListener('DOMContentLoaded', () => {
  const pages = ['auth', 'app'].map(i => document.getElementById(i));
  const look = () => { if (pages.some(p => p && !p.hidden)) { seen.disconnect(); requestAnimationFrame(() => requestAnimationFrame(() => SplashScreen.hide().catch(() => {}))); } };
  const seen = new MutationObserver(look);
  pages.forEach(p => p && seen.observe(p, { attributes: true, attributeFilter: ['hidden'] }));
  look();
});

const newer = (a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number); for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0); return false; };

window.FRDNative = {
  bars(b) { if (band !== b) { band = b; paint(); } },
  allowed: async () => (await LocalNotifications.checkPermissions()).display === 'granted',
  ask: async () => (await LocalNotifications.requestPermissions()).display === 'granted',
  // Replaces every waiting reminder. One call at a time, and nothing to do when the list has not changed.
  schedule(list) {
    const sig = JSON.stringify(list);
    return queue = queue.catch(() => {}).then(async () => {
      if (sig === last) return;
      const old = (await LocalNotifications.getPending()).notifications;
      if (old.length) await LocalNotifications.cancel({ notifications: old.map(n => ({ id: n.id })) });
      if (list.length) await LocalNotifications.schedule({ notifications: list.map((r, i) => ({
        id: i + 1, title: r.title, body: r.body, channelId: 'reminders', isExactNotification: false,
        schedule: { at: new Date(r.at), allowWhileIdle: true }, extra: { go: r.go },
      })) });
      last = sig;
    });
  },
  onOpen(fn) { LocalNotifications.addListener('localNotificationActionPerformed', e => fn(e.notification.extra?.go)); },
  onBack(fn) { if (android) App.addListener('backButton', () => { if (!fn()) App.minimizeApp(); }); },
  async shareFile(name, text) {
    const { uri } = await Filesystem.writeFile({ path: name, data: text, directory: Directory.Cache, encoding: Encoding.UTF8 });
    await Share.share({ title: name, files: [uri] });
  },
  // The Android file is installed by hand, so the app itself has to say when there is a newer one.
  async update() {
    if (!android) return null;
    const [me, r] = await Promise.all([App.getInfo(), fetch(SITE + 'download/version.json', { cache: 'no-store' })]);
    const v = String((await r.json()).android || '');
    return /^\d+\.\d+\.\d+$/.test(v) && newer(v, me.version) ? v : null;
  },
};

// iPhone only: requests to the lab server use a new connection each time instead of the web view's shared one. On a real
// iPhone the web view kept waiting for answers that the server had sent, after the connection had been idle for a minute.
// "disableRedirects" is what makes Capacitor open a separate URLSession; the lab server never redirects.
if (!android) window.FRDNative.fetch = async (url, o, ms) => {
  if (o.body != null && typeof o.body !== 'string') return fetch(url, o);
  const stop = () => new DOMException('The request was stopped.', 'AbortError');
  if (o.signal?.aborted) throw stop();
  const ask = CapacitorHttp.request({
    url, method: (o.method || 'GET').toUpperCase(), headers: Object.fromEntries(new Headers(o.headers)),
    ...(o.body == null ? {} : { data: o.body }), responseType: 'text', disableRedirects: true, connectTimeout: ms, readTimeout: ms,
  }).catch(() => { throw new TypeError('Load failed'); });
  const r = await (o.signal ? Promise.race([ask, new Promise((_, no) => o.signal.addEventListener('abort', () => no(stop()), { once: true }))]) : ask);
  const h = new Headers(); for (const [k, v] of Object.entries(r.headers || {})) if (!/^(content-encoding|content-length|set-cookie)$/i.test(k)) h.set(k, v);
  const none = [204, 205, 304].includes(r.status), json = /application\/json/i.test(h.get('content-type') || '');   // Capacitor has already parsed JSON
  return new Response(none ? null : json && r.data !== '' ? JSON.stringify(r.data) : r.data ?? '', { status: r.status, headers: h });
};
