// Sure PWA service worker.
//
// Strategy (deliberately conservative — this app is a personal finance tool):
//   - Navigations (HTML page loads): network-first. We NEVER cache authenticated
//     HTML/financial data pages. If the network is unreachable, fall back to the
//     branded offline shell only.
//   - Static build assets (fingerprinted CSS/JS under /assets, plus the manifest
//     and offline shell): cache-first, populated lazily as they're requested.
//
// Bump CACHE_VERSION whenever the offline shell assets change so old caches are
// dropped on activate.
const CACHE_VERSION = "v2";
const STATIC_CACHE = `sure-static-${CACHE_VERSION}`;
const OFFLINE_URL = "/offline";
const OFFLINE_ASSETS = [ OFFLINE_URL, "/logo-offline.svg", "/manifest" ];

// Install event - precache the offline shell and its assets
self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(STATIC_CACHE).then((cache) => cache.addAll(OFFLINE_ASSETS))
  );
  // Activate immediately
  self.skipWaiting();
});

// Activate event - clean up old caches
self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((cacheNames) => {
      return Promise.all(
        cacheNames.map((cacheName) => {
          if (cacheName !== STATIC_CACHE) {
            return caches.delete(cacheName);
          }
        })
      );
    }).then(() => {
      // Take control of all pages immediately
      return self.clients.claim();
    })
  );
});

function isStaticAsset(url) {
  return url.pathname.startsWith("/assets/") || /\.(?:css|js)$/.test(url.pathname);
}

// Fetch event
self.addEventListener("fetch", (event) => {
  const { request } = event;

  // Only handle same-origin GET requests
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  // Navigation requests (page loads): network-first, offline shell on failure.
  // Never cache the response body here - it may contain authenticated data.
  if (request.mode === "navigate") {
    event.respondWith(
      fetch(request).catch(() => caches.match(OFFLINE_URL))
    );
    return;
  }

  // Fingerprinted CSS/JS app-shell assets: cache-first, populate on miss.
  if (isStaticAsset(url)) {
    event.respondWith(
      caches.match(request).then((cached) => {
        if (cached) return cached;

        return fetch(request).then((response) => {
          if (response.ok) {
            const responseClone = response.clone();
            caches.open(STATIC_CACHE).then((cache) => cache.put(request, responseClone));
          }
          return response;
        });
      })
    );
    return;
  }

  // Offline shell assets (manifest, offline page, logo): cache-first, fall back to network.
  if (OFFLINE_ASSETS.some((asset) => url.pathname === asset)) {
    event.respondWith(
      caches.match(request).then((response) => response || fetch(request))
    );
  }
});

// Add a service worker for processing Web Push notifications:
//
// self.addEventListener("push", async (event) => {
//   const { title, options } = await event.data.json()
//   event.waitUntil(self.registration.showNotification(title, options))
// })
//
// self.addEventListener("notificationclick", function(event) {
//   event.notification.close()
//   event.waitUntil(
//     clients.matchAll({ type: "window" }).then((clientList) => {
//       for (let i = 0; i < clientList.length; i++) {
//         let client = clientList[i]
//         let clientPath = (new URL(client.url)).pathname
//
//         if (clientPath == event.notification.data.path && "focus" in client) {
//           return client.focus()
//         }
//       }
//
//       if (clients.openWindow) {
//         return clients.openWindow(event.notification.data.path)
//       }
//     })
//   )
// })
