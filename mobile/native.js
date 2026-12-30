// What the iPhone and Android apps add to the web app: reminders kept by the phone, the share sheet,
// the status bar and the back button. Bundled into www/native.js by build-web.mjs; app.js uses it as window.FRDNative.
import { Capacitor, SystemBars, SystemBarsStyle } from '@capacitor/core';
import { App } from '@capacitor/app';
import { LocalNotifications } from '@capacitor/local-notifications';
import { Filesystem, Directory, Encoding } from '@capacitor/filesystem';
import { Share } from '@capacitor/share';

const SITE = 'https://bennguyenru.github.io/frd-lab/';
const android = Capacitor.getPlatform() === 'android';
const dark = matchMedia('(prefers-color-scheme: dark)');
let band = false, last = '', queue = Promise.resolve();

const paint = () => { SystemBars.setStyle({ style: band || dark.matches ? SystemBarsStyle.Dark : SystemBarsStyle.Light }).catch(() => {}); };
dark.addEventListener('change', paint);
paint();
if (android) LocalNotifications.createChannel({ id: 'reminders', name: 'Reminders', description: 'Meetings, deadlines and the weekly report', importance: 4 }).catch(() => {});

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
