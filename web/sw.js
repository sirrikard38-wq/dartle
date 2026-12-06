// Dartle service worker: lets the app open and play with no connection.
//
//  * The app shell (page, styles, script, icons) is saved when the worker
//    installs. `__BUILD__` is replaced by tool/build.dart, so every deploy gets
//    its own cache and the old one is deleted.
//  * The page itself is fetched from the network first (so an update shows up
//    as soon as there is one) and from the saved copy when offline.
//  * Everything else from this site is saved the first time it is used.
const BUILD = '__BUILD__';
const CACHE = `dartle-${BUILD}`;
const SHELL = [
  './',
  'index.html',
  `styles.css?v=${BUILD}`,
  `main.dart.js?v=${BUILD}`,
  'manifest.webmanifest',
  'icons/icon-192.png',
  'icons/icon-512.png',
  'icons/apple-touch-icon.png',
  'icons/favicon-32.png',
  'audio/felga-boing.mp3',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(SHELL)).then(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys.filter((key) => key.startsWith('dartle-') && key !== CACHE).map((key) => caches.delete(key)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET' || new URL(request.url).origin !== self.location.origin) return;

  // The page: network first, saved copy when offline. Always checked with the
  // server (cache: 'no-cache'): GitHub Pages lets a browser keep the page for 10
  // minutes, which would show an old version right after an update.
  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request, { cache: 'no-cache' })
        .then((response) => {
          const copy = response.clone();
          caches.open(CACHE).then((cache) => cache.put('index.html', copy));
          return response;
        })
        .catch(() => caches.match('index.html')),
    );
    return;
  }

  // The online settings: always ask the server (the browser may hold a
  // copy up to 10 minutes old, and a saved copy would stick for the whole
  // build), and use the saved copy only when there is no connection.
  if (new URL(request.url).pathname.endsWith('/online.json')) {
    event.respondWith(
      fetch(request, { cache: 'no-cache' })
        .then((response) => {
          if (response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then((cache) => cache.put(request, copy));
          }
          return response;
        })
        .catch(() => caches.match(request)),
    );
    return;
  }

  // Sound (the felga boing): Safari asks for a piece of the file ("Range")
  // and plays nothing unless it gets just that piece back (206). The saved
  // copy is the whole file, so the piece is cut out of it here.
  if (request.headers.has('range')) {
    event.respondWith(piece(request).catch(() => fetch(request)));
    return;
  }

  // Everything else: the saved copy, else the network (and save it).
  event.respondWith(
    caches.match(request).then(
      (hit) =>
        hit ||
        fetch(request).then((response) => {
          if (response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then((cache) => cache.put(request, copy));
          }
          return response;
        }),
    ),
  );
});

// The asked piece ("bytes=start-end", "bytes=start-" or "bytes=-last") of the
// saved file (else the whole file from the network), as a 206 answer.
async function piece(request) {
  const whole = (await caches.match(request.url)) || (await fetch(request.url));
  if (!whole.ok) return whole;
  const body = await whole.blob();
  const size = body.size;
  const asked = /^bytes=(\d*)-(\d*)$/.exec((request.headers.get('range') || '').trim());
  let start = asked && asked[1] !== '' ? Number(asked[1]) : NaN;
  let end = asked && asked[2] !== '' ? Number(asked[2]) : size - 1;
  if (asked && asked[1] === '' && asked[2] !== '') {
    start = Math.max(0, size - Number(asked[2]));
    end = size - 1;
  }
  if (!asked || Number.isNaN(start) || start >= size || end < start) {
    return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${size}` } });
  }
  end = Math.min(end, size - 1);
  return new Response(body.slice(start, end + 1), {
    status: 206,
    statusText: 'Partial Content',
    headers: {
      'Content-Type': whole.headers.get('Content-Type') || 'audio/mpeg',
      'Content-Range': `bytes ${start}-${end}/${size}`,
      'Content-Length': String(end - start + 1),
      'Accept-Ranges': 'bytes',
    },
  });
}

// Push notifications (the Plan's reminders, sent by tool/push.dart through
// Firebase Cloud Messaging): shown here, as the app may be closed. The
// message's `data` holds the title, the words and where a tap goes.
self.addEventListener('push', (event) => {
  let message = {};
  try {
    message = event.data ? event.data.json() : {};
  } catch (_) {
    message = { data: { body: event.data ? event.data.text() : '' } };
  }
  const data = message.data || {};
  const shown = message.notification || {};
  const title = data.title || shown.title || 'Dartle';
  event.waitUntil(
    self.registration.showNotification(title, {
      body: data.body || shown.body || '',
      icon: 'icons/icon-192.png',
      badge: 'icons/icon-192.png',
      tag: data.tag || 'dartle',
      data: { link: data.link || './' },
    }),
  );
});

// A tap on it: what it is about (its link: the Plan, and in it the match,
// the training or When training?). An app already open is brought forward
// and told to go there (it stays as it was otherwise); else the app opens
// at the link.
self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  // Only a page of the app itself: a link anywhere else (never sent by the
  // app's own reminders) opens the app instead.
  let link = new URL((event.notification.data && event.notification.data.link) || './', self.registration.scope).href;
  if (!link.startsWith(self.registration.scope)) link = self.registration.scope;
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((open) => {
      for (const client of open) {
        if ('focus' in client) {
          client.postMessage({ dartleOpen: link });
          return client.focus();
        }
      }
      return self.clients.openWindow(link);
    }),
  );
});
