'use strict';

// Keeps the web app's files on the device, so a repeat visit opens from
// disk without waiting on the network, and the app opens offline.
//
// tool/web_cache_bust.dart fills in the two names below after each build
// and adds the code that registers this file to index.html. Until then
// (flutter run, a local build) nothing registers it.
//
// Every deploy changes BUILD, so the browser sees a new worker. It fetches
// the new index.html and takes over. The page that is open keeps running
// the old build until it is reloaded (lib/services/update_check.dart
// offers that), and may still ask for a part of that build it has not
// used yet. So the previous build's files stay until the build after
// this one; anything older is dropped.
//
// To switch this off for everyone, publish a sw.js that only unregisters:
//   self.addEventListener('install', () => self.skipWaiting());
//   self.addEventListener('activate', () => self.registration.unregister());

const BUILD = '__BUILD_ID__';
// The engine's folder, named after the engine revision: 'canvaskit-<rev>/'.
const ENGINE_DIR = '__ENGINE_DIR__';

const SCOPE = self.registration.scope;
const SCOPE_PATH = new URL(SCOPE).pathname;
// This build's files. A new build starts a new one.
const APP_PREFIX = 'keepflow-app-';
const APP_CACHE = APP_PREFIX + BUILD;
// Put into a build's cache by the build that replaces it.
const REPLACED = 'https://keepflow.invalid/replaced';
// The engine changes only with a Flutter upgrade, so it outlives builds.
const ENGINE_CACHE = `keepflow-engine-${ENGINE_DIR.replace(/\/$/, '')}`;

// Always from the network: the deploy check, this file, and the plain
// pages that are not part of the app.
const NETWORK_ONLY = [
  /^build_id\.txt$/,
  /^sw\.js$/,
  /^auth-callback\.html$/,
  /^(privacy|delete-account)(\/|$)/,
];

/// Where a file of the app is kept, or null if it is not kept at all.
/// `fresh` files have the build or engine in their address, so a copy the
/// browser already holds is the right one. The rest keep their address
/// from build to build and are checked with the server when first stored.
function plan(url) {
  if (url.origin !== self.location.origin) return null;
  if (!url.pathname.startsWith(SCOPE_PATH)) return null;
  const path = url.pathname.slice(SCOPE_PATH.length);
  if (NETWORK_ONLY.some((skip) => skip.test(path))) return null;
  if (/^canvaskit-[0-9a-f]+\//.test(path)) {
    // Another engine's files belong to another build.
    return path.startsWith(ENGINE_DIR) ? { cache: ENGINE_CACHE, fresh: true, path } : null;
  }
  const part = /^parts-([^/]+)\//.exec(path);
  if (part) {
    // A part of the app fetched when first used. A page only ever gets its
    // own build's: this one's, or kept ones for a page of the build before.
    return { cache: APP_PREFIX + part[1], fresh: true, kept: part[1] !== BUILD, path };
  }
  const version = url.searchParams.get('v');
  if (version !== null && version !== BUILD) return null;
  return { cache: APP_CACHE, fresh: version === BUILD, path };
}

function storable(response) {
  return response.status === 200 && response.type === 'basic' && !response.redirected;
}

async function store(cacheName, key, response) {
  try {
    const cache = await caches.open(cacheName);
    await cache.put(key, response);
  } catch (_) {
    // Out of space or private browsing: the network still works.
  }
}

async function fromCache(cacheName, key) {
  const cache = await caches.open(cacheName);
  return cache.match(key, { ignoreVary: true });
}

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    // Straight from the server: a copy the browser kept may be the last
    // build's. If the server still has the last build, give up for now;
    // the browser tries again on the next visit.
    const response = await fetch(new Request(SCOPE, { cache: 'reload' }));
    if (!storable(response)) throw new Error(`index.html: ${response.status}`);
    const html = await response.clone().text();
    if (!html.includes(BUILD)) throw new Error('index.html is from another build');
    const cache = await caches.open(APP_CACHE);
    await cache.put(SCOPE, response);
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(
      names
        .filter((name) => name.startsWith('keepflow-') && name !== APP_CACHE && name !== ENGINE_CACHE)
        .map(async (name) => {
          const cache = name.startsWith(APP_PREFIX) ? await caches.open(name) : null;
          // The build just replaced stays for the pages still running it.
          if (cache && !(await cache.match(REPLACED))) return cache.put(REPLACED, new Response(''));
          return caches.delete(name);
        }),
    );
    await self.clients.claim();
  })());
});

/// The app itself, for any of its addresses (/keepflow/insights).
async function appShell(request) {
  const kept = await fromCache(APP_CACHE, SCOPE);
  return kept ?? fetch(request);
}

async function fromCacheOrNetwork(request, where) {
  // Another build's part comes from that build's files or not at all.
  if (where.kept && !(await caches.has(where.cache))) return fetch(request);
  const kept = await fromCache(where.cache, request.url);
  if (kept) return kept;
  if (where.kept) return fetch(request);
  const direct = where.fresh || request.mode === 'navigate';
  const response = await fetch(direct ? request : new Request(request, { cache: 'no-cache' }));
  if (storable(response)) await store(where.cache, request.url, response.clone());
  return response;
}

// What another app shares into this one waits here for the app to read
// (lib/services/capture_web.dart). It never leaves the device.
const SHARED_CACHE = 'shared-into-keepflow';

async function takeShared(request) {
  const form = await request.formData();
  const said = (name) => {
    const value = form.get(name);
    return typeof value === 'string' ? value : '';
  };
  const files = form.getAll('pictures').filter((file) => typeof file !== 'string');
  await caches.delete(SHARED_CACHE);
  const cache = await caches.open(SHARED_CACHE);
  const at = (what) => new URL(`shared/${what}`, SCOPE).href;
  await Promise.all(files.map((file, i) => cache.put(at(i), new Response(file))));
  await cache.put(at('words'), new Response(JSON.stringify({
    title: said('title'),
    text: said('text'),
    url: said('url'),
    files: files.map((file) => ({ name: file.name, type: file.type })),
  })));
}

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method === 'POST' && new URL(request.url).pathname === `${SCOPE_PATH}share-target`) {
    const open = () => Response.redirect(`${SCOPE}?shared=1`, 303);
    event.respondWith(takeShared(request).then(open, open));
    return;
  }
  if (request.method !== 'GET' || request.headers.has('range')) return;
  const where = plan(new URL(request.url));
  if (!where) return;
  // A page address has no file extension; a file opened in a tab does.
  const isPage = request.mode === 'navigate' && !/\.[a-z0-9]+$/i.test(where.path);
  event.respondWith(isPage ? appShell(request) : fromCacheOrNetwork(request, where));
});

/// On the first visit the page loads before this worker exists, so it
/// sends the list of files it loaded. The browser still holds them, so
/// keeping them here costs no second download. On every visit it also
/// sends the parts of the app that are fetched when first used, so they
/// are all here before the connection is gone. A few at a time: nothing
/// is waiting for them.
async function seed(urls) {
  const queue = [...urls];
  const worker = async () => {
    for (let address = queue.shift(); address; address = queue.shift()) {
      try {
        const url = new URL(address);
        const where = plan(url);
        if (!where || where.kept || await fromCache(where.cache, url.href)) continue;
        const response = await fetch(new Request(url.href, { cache: where.fresh ? 'default' : 'no-cache' }));
        if (storable(response)) await store(where.cache, url.href, response);
      } catch (_) {
        // It is stored when the app next asks for it.
      }
    }
  };
  await Promise.all(Array.from({ length: 6 }, worker));
}

self.addEventListener('message', (event) => {
  const data = event.data;
  if (!data || data.build !== BUILD || !Array.isArray(data.seed)) return;
  event.waitUntil(seed(data.seed));
});
