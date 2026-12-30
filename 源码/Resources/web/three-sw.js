// Three.js 离线镜像的 Service Worker。
// 在线时正常走网络；网络失败时，把同一路径映射到本地镜像 /__three/<host><path>。
const ORIGIN = self.__THREE_ORIGIN || "http://127.0.0.1:8765";

self.addEventListener("install", event => {
  self.skipWaiting();
});

self.addEventListener("activate", event => {
  event.waitUntil(self.clients.claim());
});

function mirrorURL(url) {
  const host = url.hostname;
  if (!host) return null;
  return ORIGIN + "/__three/" + host + url.pathname;
}

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin === ORIGIN) return;
  if (url.protocol !== "http:" && url.protocol !== "https:") return;

  event.respondWith(
    fetch(request).catch(() => {
      const local = mirrorURL(url);
      if (!local) throw new Error("offline");
      return fetch(local).then(response => {
        if (response.ok) return response;
        throw new Error("mirror missing: " + url.pathname);
      });
    })
  );
});
