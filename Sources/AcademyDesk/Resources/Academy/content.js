'use strict';
(() => {
  if (window.__matLoaded) return;
  window.__matLoaded = true;
  const api = globalThis.browser ?? globalThis.chrome;

  // Элементы, которые переводить нельзя: формулы MathJax/KaTeX, редакторы ответа, код, картинки, служебная шапка.
  const ATOMIC = [
    'mjx-container', '.mjpage', '.MathJax', '.katex', 'svg', 'math', 'img', 'canvas',
    'script', 'style', 'code', 'pre', 'textarea', 'input', 'select', 'iframe',
    '.mq-editable-field', '.mq-math-mode', '[contenteditable=""]', '[contenteditable="true"]',
    '.ql-editor', '.ace_editor', '.notranslate',
    '#topBarContainer', '[class^="coursesMenu"]', '[class^="xpGoalsDialog"]',
  ].join(',');

  const BATCH_UNITS = 12, BATCH_CHARS = 1800, CONCURRENCY = 6;

  const done = new WeakMap();
  const pending = new WeakSet();
  let fails = new WeakMap();
  let netFails = new WeakMap();
  const all = new Set();
  let trCache = new Map();
  let enabled = true, generation = 0, inFlight = 0, errors = 0, lastError = '', mutating = false;
  let lastReportedTitle = '';

  const isBlock = (el) => {
    const d = getComputedStyle(el).display;
    return (d !== 'inline' && d !== 'contents' && d !== 'none') || el.tagName === 'TD' || el.tagName === 'LI';
  };
  const hasWords = (s) => /[A-Za-z]{2,}/.test(s);
  const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

  const isEditableActiveIn = (el) => {
    const a = document.activeElement;
    if (!a || !el.contains(a)) return false;
    return a.matches('input, textarea, select, [contenteditable=""], [contenteditable="true"], .mq-editable-field, .ql-editor, .ace_editor')
      || !!a.closest('.mq-editable-field, .ql-editor, .ace_editor');
  };

  function blockOf(node) {
    for (let el = node.parentElement; el && el !== document.body; el = el.parentElement) {
      if (isBlock(el)) return el;
    }
    return null;
  }

  function serialize(unit) {
    const nodes = [];
    const kinds = [];   // 'x' or 'g'
    const top = new Set();
    const walk = (parent) => {
      let s = '';
      for (const n of parent.childNodes) {
        if (n.nodeType === 3) { s += esc(n.data); continue; }
        if (n.nodeType !== 1) continue;
        const i = nodes.push(n) - 1;
        if (parent === unit) top.add(i);
        if (n.matches(ATOMIC) || isBlock(n) || !hasWords(n.textContent)) {
          kinds[i] = 'x';
          s += `<x i="${i}"></x>`;
        } else {
          kinds[i] = 'g';
          s += `<g${i}>${walk(n)}</g${i}>`;
        }
      }
      return s;
    };
    const src = walk(unit).replace(/\s+/g, ' ').trim();
    nodes.top = top;
    nodes.kinds = kinds;
    return { src, nodes };
  }

  function collect(root) {
    const units = new Set();
    const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (t) => (hasWords(t.data) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT),
    });
    for (let t; (t = w.nextNode()); ) {
      const p = t.parentElement;
      if (!p || p.closest(ATOMIC)) continue;
      const u = blockOf(t);
      if (!u || units.has(u) || pending.has(u)) continue;
      if (isEditableActiveIn(u)) continue;
      const d = done.get(u);
      if (d && u.textContent === d.text) continue;
      if ((fails.get(u) || 0) >= 3 || (netFails.get(u) || 0) >= 4) continue;
      units.add(u);
    }
    const out = [];
    for (const u of units) {
      if (/\\\(|\\\[|\$[^$]+\$/.test(u.textContent)) continue;
      const { src, nodes } = serialize(u);
      if (!hasWords(src.replace(/<[^>]+>/g, ''))) continue;
      out.push({ u, src, nodes });
    }
    return out;
  }

  const endsWithPunct = (n) =>
    /[,.;:]$/.test((n.querySelector?.('title')?.textContent ?? n.textContent ?? '').trim());

  // Строгая проверка типа ('x' vs 'g') и кратности каждой метки (без дублей и подмен).
  function build(tr, nodes, repair = false) {
    const norm = tr.replace(/<x\s+i\s*=\s*["']?(\d+)["']?\s*\/?>(\s*<\/x>)?/gi, '<x i="$1"></x>');
    const doc = new DOMParser().parseFromString(`<body>${norm}</body>`, 'text/html');
    const used = new Set();
    const kinds = nodes.kinds || [];
    let invalid = false;
    let afterPunct = false;

    const make = (src, target) => {
      for (const n of Array.from(src.childNodes)) {
        if (n.nodeType === 3) {
          target.append(afterPunct ? n.data.replace(/^(\s*)[,.;:]/, '$1') : n.data);
          afterPunct = false;
          continue;
        }
        if (n.nodeType !== 1) continue;
        const tag = n.tagName.toLowerCase();
        let m;
        if (tag === 'x') {
          const i = +n.getAttribute('i');
          if (!Number.isInteger(i) || !nodes[i] || (kinds[i] && kinds[i] !== 'x') || used.has(i)) {
            invalid = true;
            continue;
          }
          used.add(i);
          target.append(nodes[i]);
          afterPunct = endsWithPunct(nodes[i]);
        } else if ((m = /^g(\d+)$/.exec(tag))) {
          const i = +m[1];
          if (!nodes[i] || (kinds[i] && kinds[i] !== 'g') || used.has(i)) {
            invalid = true;
            make(n, target);
            continue;
          }
          used.add(i);
          const el = nodes[i];
          el.replaceChildren();
          make(n, el);
          target.append(el);
        } else if (tag === 'br') {
          target.append(document.createElement('br'));
        } else {
          make(n, target);
        }
      }
    };

    const frag = document.createDocumentFragment();
    make(doc.body, frag);

    if (!invalid && repair && used.size < nodes.length) {
      const top = nodes.top || new Set();
      const missing = nodes.map((_, i) => i).filter((i) => !used.has(i));
      if (missing.every((i) => top.has(i))) {
        for (const i of missing) {
          let prev = -1;
          for (let j = i - 1; j >= 0; j--) if (top.has(j) && used.has(j)) { prev = j; break; }
          if (prev >= 0) nodes[prev].after(nodes[i]); else frag.prepend(nodes[i]);
          used.add(i);
        }
      }
    }
    return { frag, complete: !invalid && used.size === nodes.length };
  }

  function apply(item, tr) {
    const { u, src, nodes } = item;
    if (!u.isConnected || isEditableActiveIn(u)) return false;

    // Защита от переиспользованного DOM-узла при быстром переходе к следующему шагу урока.
    const currentCheck = serialize(u);
    if (currentCheck.src !== src) return false;
    const liveNodes = currentCheck.nodes;

    const orig = Array.from(u.childNodes);
    const origKids = liveNodes.map((n) => Array.from(n.childNodes));
    const repair = (fails.get(u) || 0) >= 1;
    const clones = liveNodes.map((n) => n.cloneNode(false));
    clones.top = liveNodes.top;
    clones.kinds = liveNodes.kinds;
    const probe = build(tr, clones, repair);
    if (!probe.complete) {
      fails.set(u, (fails.get(u) || 0) + 1);
      api.runtime.sendMessage({ type: 'invalidate', sources: [src] });
      return false;
    }

    const was = mutating;
    mutating = true;
    const { frag } = build(tr, liveNodes, repair);
    u.replaceChildren(frag);
    mutating = was;
    done.set(u, { src, tr, nodes: liveNodes, orig, origKids, text: u.textContent, repair });
    trCache.set(src, tr);
    all.add(u);
    return true;
  }

  function showOriginal(u) {
    const d = done.get(u);
    if (!d) return;
    d.nodes.forEach((n, i) => n.replaceChildren(...d.origKids[i]));
    u.replaceChildren(...d.orig);
    d.text = u.textContent;
  }

  function showTranslation(u) {
    const d = done.get(u);
    if (!d) return;
    const { frag } = build(d.tr, d.nodes, d.repair);
    u.replaceChildren(frag);
    d.text = u.textContent;
  }

  function keepScroll(fn) {
    if (scrollY < 1) return fn();
    let el = document.elementFromPoint(innerWidth / 2, Math.min(120, innerHeight / 3));
    while (el && el !== document.body && !isBlock(el)) el = el.parentElement;
    const anchor = el && el !== document.body && el !== document.documentElement ? el : null;
    const before = anchor?.getBoundingClientRect().top;
    try { return fn(); } finally {
      if (anchor?.isConnected) {
        const d = anchor.getBoundingClientRect().top - before;
        if (Math.abs(d) >= 1) scrollBy(0, d);
      }
    }
  }

  const inView = (u) => {
    const r = u.getBoundingClientRect();
    return r.bottom > -200 && r.top < innerHeight + 400 && r.width > 0;
  };

  function detectLessonTitle() {
    const selectors = [
      '#taskName', '.taskName', '[class*="lessonTitle"]', '[class*="topicName"]',
      'h1', 'h2'
    ];
    for (const sel of selectors) {
      const el = document.querySelector(sel);
      const txt = el?.textContent?.replace(/\s+/g, ' ').trim();
      if (txt && txt.length >= 2 && txt.length <= 120) return txt;
    }
    return (document.title || 'MathAcademy').replace(/\s*[-|–]\s*Math Academy$/i, '').trim();
  }

  function reportStatus() {
    const title = detectLessonTitle();
    lastReportedTitle = title;
    try {
      api.runtime.sendMessage({
        type: 'status',
        translate: enabled,
        dark: window.__matDark ? window.__matDark.get() : null,
        inFlight,
        errors,
        lastError,
        lessonTitle: title,
      });
    } catch {}
  }

  async function runBatch(batch) {
    const gen = generation;
    inFlight++; reportStatus();
    try {
      const res = await Promise.race([
        api.runtime.sendMessage({ type: 'translate', sources: batch.map((b) => b.src) }),
        new Promise((_, rej) => setTimeout(() => rej(new Error('Перевод не ответил за 90 с')), 90000)),
      ]);
      if (gen !== generation) return;
      if (!res?.ok) throw new Error(res?.error || 'Нет ответа от переводчика');
      mutating = true;
      keepScroll(() => batch.forEach((b, i) => {
        if (res.t[i] && enabled && b.u.isConnected) apply(b, res.t[i]);
      }));
      mutating = false;
      errors = 0; lastError = '';
    } catch (e) {
      errors++; lastError = String(e.message || e);
      batch.forEach((b) => netFails.set(b.u, (netFails.get(b.u) || 0) + 1));
      if (gen === generation && !lastError.includes('Нет ключа')) {
        setTimeout(() => schedule(0), 3000);
      }
    } finally {
      batch.forEach((b) => pending.delete(b.u));
      inFlight--; reportStatus();
      if (gen !== generation && enabled) schedule();
    }
  }

  let queue = [];
  function pump() {
    while (inFlight < CONCURRENCY && queue.length) {
      const batch = [];
      let chars = 0;
      while ((queue.length && batch.length < BATCH_UNITS && chars + queue[0].src.length <= BATCH_CHARS) || (queue.length && !batch.length)) {
        const it = queue.shift(); batch.push(it); chars += it.src.length;
      }
      runBatch(batch).then(pump);
    }
  }

  function scan() {
    const title = detectLessonTitle();
    if (title !== lastReportedTitle) reportStatus();
    if (!enabled) return;
    const items = collect(document.body);
    if (!items.length) return;
    items.forEach((it) => pending.add(it.u));
    items.sort((a, b) => inView(b.u) - inView(a.u));
    queue.push(...items);
    pump();
  }

  let timer = 0;
  const schedule = (ms = 250) => { clearTimeout(timer); timer = setTimeout(scan, ms); };

  function instant(recs) {
    const roots = new Set();
    for (const r of recs) {
      if (r.type === 'attributes') continue;
      const t = r.target.nodeType === 1 ? r.target : r.target.parentElement;
      if (t && t.isConnected && t.textContent.length < 2000) roots.add(t);
    }
    mutating = true;
    keepScroll(() => {
      for (const root of roots) {
        for (const it of collect(root)) {
          const tr = trCache.get(it.src);
          if (tr) apply(it, tr);
        }
      }
    });
    mutating = false;
  }

  new MutationObserver((recs) => {
    if (mutating) return;
    if (!enabled) {
      const title = detectLessonTitle();
      if (title !== lastReportedTitle) reportStatus();
      return;
    }
    if (trCache.size) instant(recs);
    schedule();
  }).observe(document.body, {
    childList: true,
    subtree: true,
    characterData: true,
    attributes: true,
    attributeFilter: ['style', 'class'],
  });

  setInterval(() => {
    if (enabled && !inFlight && document.visibilityState === 'visible') scan();
  }, 2500);

  function setEnabled(next) {
    if (enabled === !!next) return;
    enabled = !!next;
    generation++;
    queue = [];
    errors = 0; lastError = '';
    mutating = true;
    keepScroll(() => {
      for (const u of all) {
        if (u.isConnected) (enabled ? showTranslation : showOriginal)(u);
      }
    });
    mutating = false;
    if (enabled) {
      netFails = new WeakMap();
      scan();
    }
    reportStatus();
  }

  function retryNow() {
    generation++;
    queue = [];
    fails = new WeakMap();
    netFails = new WeakMap();
    errors = 0; lastError = '';
    if (enabled) scan();
    reportStatus();
  }

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg?.type === 'toggle') setEnabled(!enabled);
    else if (msg?.type === 'setTranslate') setEnabled(!!msg.on);
    else if (msg?.type === 'setDark') { window.__matDark?.set(!!msg.on); }
    else if (msg?.type === 'retryTranslate') { retryNow(); }
    else if (msg?.type === 'clearMemoryCache') { trCache.clear(); retryNow(); }
    else if (msg?.type !== 'state') return;
    sendResponse({
      translate: enabled,
      dark: window.__matDark ? window.__matDark.get() : null,
      inFlight,
      error: errors ? lastError : '',
      lessonTitle: detectLessonTitle(),
    });
  });

  api.runtime.sendMessage({ type: 'settings' }).then((s) => {
    enabled = s?.autoTranslate !== false;
    reportStatus();
    if (enabled) scan();
  });
})();
