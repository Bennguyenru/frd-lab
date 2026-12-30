// Copies the web app into www/ for the phone apps and adds native.js. Run through "npm run sync".
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { build } from 'esbuild';
const root = new URL('..', import.meta.url).pathname, www = new URL('www/', import.meta.url).pathname;
rmSync(www, { recursive: true, force: true });
mkdirSync(www);
for (const f of ['app.js', 'stack.js', 'config.js', 'fonts', 'icons', 'vendor']) cpSync(root + f, www + f, { recursive: true });
let h = readFileSync(root + 'index.html', 'utf8');
const swap = (a, b) => { if (!h.includes(a)) throw new Error('index.html changed, not found: ' + a); h = h.replace(a, b); };
swap('<link rel="manifest" href="manifest.webmanifest">\n', '');
swap('https://api.unpaywall.org;', 'https://api.unpaywall.org https://bennguyenru.github.io;');
swap('<script src="stack.js">', '<script src="native.js"></script>\n<script src="stack.js">');
writeFileSync(www + 'index.html', h);
// Shown when the phone's web component is too old, or the page cannot load.
writeFileSync(www + 'old.html', `<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>FRD Lab</title><body style="font:17px/1.5 system-ui,sans-serif;margin:0;padding:80px 28px;color:#00033d;background:#fff"><h1 style="font-size:26px">Please update your phone</h1><p>FRD Lab needs a newer version of Android System WebView. Open Google Play, search for <b>Android System WebView</b> and Google Chrome, update both, then open FRD Lab again.</p></body></html>`);
await build({ entryPoints: [new URL('native.js', import.meta.url).pathname], outfile: www + 'native.js', bundle: true, minify: true, format: 'iife', target: ['safari16', 'chrome100'] });
