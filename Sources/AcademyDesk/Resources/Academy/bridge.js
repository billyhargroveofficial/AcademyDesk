'use strict';
(() => {
  if (window.__adBridgeInstalled) return;
  window.__adBridgeInstalled = true;

  const listeners = new Set();

  window.__adReceive = (msg) => {
    let response = null;
    for (const fn of listeners) {
      try {
        fn(msg, {}, (res) => { response = res; });
      } catch (e) {
        console.warn('[AcademyDesk bridge]', e);
      }
    }
    return response;
  };

  const runtime = {
    sendMessage(msg) {
      const handler = window.webkit?.messageHandlers?.ma;
      if (!handler) return Promise.resolve({ ok: false, error: 'Native bridge unavailable' });
      return handler.postMessage(msg);
    },
    onMessage: {
      addListener(fn) { listeners.add(fn); },
      removeListener(fn) { listeners.delete(fn); },
    },
  };

  globalThis.chrome = globalThis.chrome || {};
  globalThis.chrome.runtime = runtime;
  globalThis.browser = globalThis.chrome;
})();
