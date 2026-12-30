// Three.js 拦截脚本。经本地服务打开的 HTML 会在 <head> 开头被注入：
//   <script>window.__THREE_MAP=[...];window.__THREE_ONLINE=true;</script>
//   <script src="/__three/intercept.js"></script>
// 本脚本是同步阻塞脚本，保证在页面里的模块脚本执行之前完成改写。
// 职责：
// 1. 在线时注册 Service Worker，让之后的请求都能在断网时回退到本地镜像
// 2. 断网时改写页面里的 importmap 与模块脚本地址，并把 fetch 指向镜像
(function () {
  const online = window.__THREE_ONLINE !== false;
  const map = new Map();
  const inline = Array.isArray(window.__THREE_MAP) ? window.__THREE_MAP : [];
  inline.forEach(entry => {
    if (entry && entry.remote && entry.local) map.set(entry.remote, entry.local);
  });

  function toLocal(url) {
    if (!url) return url;
    const exact = map.get(url);
    if (exact) return exact;
    let best = null;
    for (const [remote, local] of map) {
      if (url.startsWith(remote) && (!best || remote.length > best.remote.length)) {
        best = { remote, local };
      }
    }
    return best ? best.local + url.slice(best.remote.length) : url;
  }

  function rewriteImportMapText(text) {
    let changed = false;
    const result = text.replace(/https?:\/\/[^"'\s]+/g, url => {
      const local = toLocal(url);
      if (local !== url) changed = true;
      return local;
    });
    return changed ? result : null;
  }

  function rewriteNode(node) {
    if (!node || node.nodeType !== 1) return;
    if (node.tagName !== "SCRIPT") return;
    const src = node.getAttribute("src");
    if (src) {
      const local = toLocal(src);
      if (local !== src) node.setAttribute("src", local);
    }
    const type = (node.getAttribute("type") || "").toLowerCase();
    if (type === "importmap") {
      const rewritten = rewriteImportMapText(node.textContent || "");
      if (rewritten !== null) node.textContent = rewritten;
    }
  }

  function patchFetch() {
    if (!window.fetch) return;
    const original = window.fetch.bind(window);
    window.fetch = function (input, init) {
      const url = typeof input === "string" ? input : (input && input.url);
      const local = toLocal(url);
      if (local && local !== url) return original(local, init);
      return original(input, init).catch(error => {
        const fallback = toLocal(url);
        if (fallback && fallback !== url) return original(fallback, init);
        throw error;
      });
    };
  }

  function patchScriptElement() {
    const descriptor = Object.getOwnPropertyDescriptor(HTMLScriptElement.prototype, "src");
    if (!descriptor || !descriptor.set) return;
    Object.defineProperty(HTMLScriptElement.prototype, "src", {
      configurable: true,
      get: descriptor.get,
      set(value) { descriptor.set.call(this, toLocal(value)); }
    });
  }

  function observeDocument() {
    const walk = node => {
      if (!node || node.nodeType !== 1) return;
      rewriteNode(node);
      if (node.childNodes) node.childNodes.forEach(walk);
    };
    document.childNodes.forEach(walk);
    const observer = new MutationObserver(records => {
      records.forEach(record => record.addedNodes.forEach(walk));
    });
    observer.observe(document.documentElement || document, { childList: true, subtree: true });
  }

  function registerServiceWorker() {
    if (!("serviceWorker" in navigator)) return;
    navigator.serviceWorker.register("/__three/sw.js", { scope: "/" }).catch(() => {});
  }

  function apply() {
    if (map.size === 0 && online) {
      // 没有镜像表时，从接口补一次，供之后的页面使用
      fetch("/__three/map", { cache: "no-store" })
        .then(response => response.json())
        .then(data => {
          (data.map || []).forEach(entry => map.set(entry.remote, entry.local));
          registerServiceWorker();
        })
        .catch(() => {});
      return;
    }
    if (online) {
      registerServiceWorker();
      return;
    }
    patchFetch();
    patchScriptElement();
    observeDocument();
  }

  apply();
})();
