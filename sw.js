/* 拾拾室內設計｜案件進度表 Service Worker
   更新 app 時，請把 CACHE_NAME 的版本號 +1（例如 shihshih-hub-v6），
   使用者下次開啟時就會抓到新版並清掉舊快取。 */
"use strict";

var CACHE_NAME = "shihshih-hub-v6";
var APP_SHELL = [
  "./",
  "./index.html",
  "./config.js",
  "./manifest.webmanifest",
  "./icons/icon-192.png",
  "./icons/icon-512.png",
  "./icons/icon-maskable-512.png",
  "./icons/apple-touch-icon.png"
];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(function (cache) { return cache.addAll(APP_SHELL); })
      .then(function () { return self.skipWaiting(); })
  );
});

self.addEventListener("activate", function (event) {
  event.waitUntil(
    caches.keys()
      .then(function (keys) {
        return Promise.all(keys.map(function (key) {
          return key === CACHE_NAME ? null : caches.delete(key);
        }));
      })
      .then(function () { return self.clients.claim(); })
  );
});

self.addEventListener("fetch", function (event) {
  var request = event.request;
  if (request.method !== "GET") return;

  var url = new URL(request.url);
  /* Supabase API / Storage 是跨網域請求，永遠不快取，直接走網路 */
  if (url.origin !== self.location.origin) return;

  /* config.js：network-first，填好 Supabase 設定重新上傳後立刻生效，
     離線時才退回快取版本 */
  if (url.pathname.endsWith("/config.js")) {
    event.respondWith(
      fetch(request)
        .then(function (response) {
          var copy = response.clone();
          caches.open(CACHE_NAME).then(function (cache) {
            cache.put(request, copy);
          });
          return response;
        })
        .catch(function () {
          return caches.match(request, { ignoreSearch: true });
        })
    );
    return;
  }

  /* 頁面導覽：先走網路拿最新版，離線時退回快取的 index.html */
  if (request.mode === "navigate") {
    event.respondWith(
      fetch(request)
        .then(function (response) {
          var copy = response.clone();
          caches.open(CACHE_NAME).then(function (cache) {
            cache.put("./index.html", copy);
          });
          return response;
        })
        .catch(function () {
          return caches.match("./index.html", { ignoreSearch: true })
            .then(function (cached) {
              return cached || caches.match("./", { ignoreSearch: true });
            });
        })
    );
    return;
  }

  /* App shell 靜態資源：cache-first，沒快取才走網路並存入快取 */
  event.respondWith(
    caches.match(request, { ignoreSearch: true }).then(function (cached) {
      if (cached) return cached;
      return fetch(request).then(function (response) {
        if (response && response.ok) {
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
