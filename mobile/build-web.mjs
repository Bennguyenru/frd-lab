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
await build({ entryPoints: [new URL('native.js', import.meta.url).pathname], outfile: www + 'native.js', bundle: true, minify: true, format: 'iife', target: ['safari16', 'chrome100'] });
