var CACHE_NAME = 'husseiniya-attendance-shell-v8';
var SHELL = ['./', './index.html', './manifest.webmanifest', './assets/school-icon.svg'];

self.addEventListener('install', function (event) {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(function (cache) { return cache.addAll(SHELL); })
      .then(function () { return self.skipWaiting(); })
  );
});

self.addEventListener('activate', function (event) {
  event.waitUntil(
    caches.keys().then(function (keys) {
      return Promise.all(keys.map(function (key) {
        if (key !== CACHE_NAME) return caches.delete(key);
        return Promise.resolve(false);
      }));
    }).then(function () { return self.clients.claim(); })
  );
});

self.addEventListener('fetch', function (event) {
  var request = event.request;
  if (request.method !== 'GET') return;
  var url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (url.pathname.indexOf('/rest/') !== -1 ||
      url.pathname.indexOf('/auth/') !== -1 ||
      url.pathname.indexOf('/functions/') !== -1) return;

  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request).then(function (response) {
        var copy = response.clone();
        caches.open(CACHE_NAME).then(function (cache) {
          cache.put('./index.html', copy);
        });
        return response;
      }).catch(function () {
        return caches.match('./index.html');
      })
    );
    return;
  }

  event.respondWith(
    caches.match(request).then(function (cached) {
      if (cached) return cached;
      return fetch(request).then(function (response) {
        if (response.ok) {
          var copy = response.clone();
          caches.open(CACHE_NAME).then(function (cache) {
            cache.put(request, copy);
          });
        }
        return response;
      });
    })
  );
});

self.addEventListener('notificationclick', function (event) {
  event.notification.close();
  var data = event.notification.data || {};
  var target = data.url || './';
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (windows) {
      for (var i = 0; i < windows.length; i++) {
        if ('focus' in windows[i]) return windows[i].focus();
      }
      return self.clients.openWindow(target);
    })
  );
});

self.addEventListener('push', function (event) {
  var payload = { title: 'مدرسة الحسينية الثانوية العسكرية', body: 'لديك إشعار جديد.' };
  try {
    if (event.data) {
      var incoming = event.data.json();
      if (incoming.title) payload.title = incoming.title;
      if (incoming.body) payload.body = incoming.body;
      if (incoming.url) payload.url = incoming.url;
    }
  } catch (error) {
    if (event.data) payload.body = event.data.text();
  }
  event.waitUntil(
    self.registration.showNotification(payload.title || 'إشعار جديد', {
      body: payload.body || 'لديك إشعار جديد.',
      icon: './assets/school-icon.svg',
      badge: './assets/school-icon.svg',
      silent: false,
      vibrate: [200, 100, 200],
      requireInteraction: true,
      timestamp: Date.now(),
      data: { url: payload.url || './' }
    })
  );
});
