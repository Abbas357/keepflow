// How fast the web app starts: `node tool/measure_start.mjs [folder] [--runs 3] [--json out.json]`.
//
// Opens a release build (default build/web, after tool/web_cache_bust.dart) in headless
// Chromium, on a fast connection and on a slowed one (1.6 Mbps down, 750 kbps up, 150 ms
// delay, processor slowed four times: close to a mid-range phone on 4G). For a first
// visit and a repeat visit it records the bytes the server sent and the time until the
// page's own loading screen, the app's frame and a ledger that can be used.
// Needs Node and Playwright with its Chromium. The server here answers like GitHub Pages:
// gzip, files kept for 10 minutes, unknown addresses get 404.html.
import { createServer } from 'node:http';
import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { extname, join, normalize, resolve } from 'node:path';
import { gzipSync } from 'node:zlib';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
let chromium;
try {
  ({ chromium } = require('playwright'));
} catch (_) {
  // A cloud session keeps Playwright outside the project.
  ({ chromium } = require('/opt/node-tools/node_modules/playwright'));
}

const args = process.argv.slice(2);
const option = (name, fallback) => {
  const at = args.indexOf(name);
  return at < 0 ? fallback : args.splice(at, 2)[1];
};
const runs = Number(option('--runs', 3));
const jsonFile = option('--json', null);
const root = resolve(args[0] ?? 'build/web');
const base = /<base href="([^"]+)"/.exec(readFileSync(join(root, 'index.html'), 'utf8'))?.[1] ?? '/';

const types = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript',
  '.json': 'application/json', '.wasm': 'application/wasm', '.css': 'text/css',
  '.svg': 'image/svg+xml', '.txt': 'text/plain', '.png': 'image/png', '.ttf': 'font/ttf',
  '.otf': 'font/otf', '.symbols': 'text/plain', '.bin': 'application/octet-stream',
};
const squeezed = new Set(['.html', '.js', '.mjs', '.json', '.wasm', '.css', '.svg', '.txt', '.symbols']);
const kept = new Map();
let sent = 0, lastRequest = 0;

function answer(file, status, request, response) {
  const stat = statSync(file);
  const tag = `"${stat.size}-${stat.mtimeMs}"`;
  const headers = { 'Content-Type': types[extname(file)] ?? 'application/octet-stream', 'Cache-Control': 'max-age=600', ETag: tag };
  if (status === 200 && request.headers['if-none-match'] === tag) {
    response.writeHead(304, headers).end();
    return;
  }
  let body = kept.get(file + tag);
  if (!body) {
    body = readFileSync(file);
    if (squeezed.has(extname(file))) body = gzipSync(body, { level: 9 });
    kept.set(file + tag, body);
  }
  if (squeezed.has(extname(file))) headers['Content-Encoding'] = 'gzip';
  headers['Content-Length'] = body.length;
  sent += body.length;
  response.writeHead(status, headers).end(body);
}

const server = createServer((request, response) => {
  lastRequest = Date.now();
  const path = decodeURIComponent(new URL(request.url, 'http://x').pathname);
  if (!path.startsWith(base)) {
    response.writeHead(404).end();
    return;
  }
  let file = normalize(join(root, path.slice(base.length)));
  if (!file.startsWith(root)) file = root;
  if (existsSync(file) && statSync(file).isDirectory()) file = join(file, 'index.html');
  if (existsSync(file)) return answer(file, 200, request, response);
  const missing = join(root, '404.html');
  return existsSync(missing) ? answer(missing, 404, request, response) : answer(join(root, 'index.html'), 200, request, response);
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const address = `http://127.0.0.1:${server.address().port}${base}`;

const profiles = [
  { name: 'fast', viewport: { width: 1366, height: 768 }, scale: 1 },
  {
    name: 'slowed', viewport: { width: 412, height: 915 }, scale: 2, cpu: 4,
    network: { offline: false, latency: 150, downloadThroughput: (1.6 * 1024 * 1024) / 8, uploadThroughput: (750 * 1024) / 8 },
  },
];

const quiet = async (ms) => {
  while (Date.now() - lastRequest < ms) await new Promise((done) => setTimeout(done, 250));
};

async function visit(page, open) {
  const from = sent;
  await open();
  await page.waitForFunction(() => performance.getEntriesByName('cashflow-ready').length > 0, null, { timeout: 240000, polling: 100 });
  const times = await page.evaluate(() => {
    const at = (name) => Math.round(performance.getEntriesByName(name)[0]?.startTime ?? -1);
    return { page: at('first-contentful-paint'), frame: at('cashflow-frame'), ledger: at('cashflow-ready') };
  });
  const bytes = sent - from;
  // The rest of the app is fetched in the background once the ledger is up.
  await quiet(4000);
  return { ...times, bytes, bytesInAll: sent - from };
}

const browser = await chromium.launch();
const results = [];
for (const profile of profiles) {
  for (let run = 0; run < runs; run++) {
    const context = await browser.newContext({ viewport: profile.viewport, deviceScaleFactor: profile.scale });
    const page = await context.newPage();
    const devtools = await context.newCDPSession(page);
    if (profile.network) {
      await devtools.send('Network.enable');
      await devtools.send('Network.emulateNetworkConditions', profile.network);
    }
    if (profile.cpu) await devtools.send('Emulation.setCPUThrottlingRate', { rate: profile.cpu });
    const first = await visit(page, () => page.goto(address, { waitUntil: 'commit' }));
    const repeat = await visit(page, () => page.reload({ waitUntil: 'commit' }));
    results.push({ profile: profile.name, run, first, repeat });
    await context.close();
  }
}
await browser.close();
server.close();

const median = (list) => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];
const row = (profile, which) => {
  const of = (key) => median(results.filter((r) => r.profile === profile).map((r) => r[which][key]));
  const seconds = (key) => (of(key) / 1000).toFixed(2).padStart(7) + ' s';
  const megabytes = (key) => (of(key) / 1e6).toFixed(2).padStart(6) + ' MB';
  return `${profile.padEnd(7)} ${which.padEnd(7)} ${megabytes('bytes')} ${megabytes('bytesInAll')} ${seconds('page')} ${seconds('frame')} ${seconds('ledger')}`;
};
console.log(`${root}, ${runs} runs each, the middle one shown`);
console.log('                 to open   in all  loading   app frame   ledger');
for (const profile of profiles) for (const which of ['first', 'repeat']) console.log(row(profile.name, which));
if (jsonFile) writeFileSync(jsonFile, JSON.stringify(results, null, 2));
