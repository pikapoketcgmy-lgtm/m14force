// The clock-in app moved to /staff/ (it has its own service worker there).
// This old root worker removes itself and its cache so the booking site at / always loads fresh.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => {
  e.waitUntil((async () => {
    const ks = await caches.keys();
    await Promise.all(ks.filter(k => k.startsWith('m14-shell-')).map(k => caches.delete(k)));
    await self.registration.unregister();
  })());
});
