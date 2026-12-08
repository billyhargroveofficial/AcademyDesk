'use strict';
(() => {
  const host = (location.hostname || '').toLowerCase();
  if (!(host === 'mathacademy.com' || host.endsWith('.mathacademy.com'))) return;

  const KEY = 'mat-dark';
  const root = document.documentElement;

  function updatePageKind() {
    const p = (location.pathname || '').toLowerCase();
    let kind = 'other';
    if (p === '/learn' || p.startsWith('/learn/')) kind = 'learn';
    else if (p.startsWith('/topics/')) kind = 'topic';
    else if (p === '/login' || p.startsWith('/login/')) kind = 'login';
    else if (p.startsWith('/courses')) kind = 'course';
    else if (
      p.startsWith('/tasks') ||
      p.startsWith('/lessons') ||
      p.startsWith('/reviews') ||
      p.startsWith('/quizzes') ||
      p.startsWith('/assessments') ||
      p.startsWith('/diagnostics') ||
      p.startsWith('/multisteps')
    ) {
      kind = 'task';
    }
    if (root.dataset.adPage !== kind) {
      root.dataset.adPage = kind;
    }
  }
  updatePageKind();

  function apply(on) {
    try { localStorage.setItem(KEY, on ? '1' : '0'); } catch {}
    root.classList.toggle('mat-dark', !!on);
    window.__matDarkState = !!on;
    window.__matDark?.onChange?.(!!on);
  }

  let initial = true;
  if (typeof window.__adInitialDark === 'boolean') {
    initial = window.__adInitialDark;
  } else {
    try { initial = localStorage.getItem(KEY) !== '0'; } catch {}
  }

  window.__matDark = {
    get: () => !!window.__matDarkState,
    set: (on) => { apply(!!on); return !!on; },
    toggle: () => {
      const next = !window.__matDarkState;
      apply(next);
      try {
        window.webkit?.messageHandlers?.ma?.postMessage({ type: 'darkToggled', dark: next });
      } catch {}
      return next;
    },
    onChange: null,
  };

  apply(initial);

  // Notify native cover that dark class is applied
  try {
    window.webkit?.messageHandlers?.ma?.postMessage({ type: 'themeReady', dark: !!window.__matDarkState });
  } catch {}

  // ============================================================================
  // Universal Narrow-Column Reflow Engine (works across /learn, /topics, /courses,
  // and ALL interactive tasks: lessons, reviews, quizzes, assessments, diagnostics!)
  // ============================================================================
  const NARROW_BREAKPOINT = 1120;
  const AD_ATTRS = [
    'data-ad-fit',
    'data-ad-fixed-fit',
    'data-ad-progress-track',
    'data-ad-progress-seg',
    'data-ad-progress-row',
    'data-ad-compact-pad',
    'data-ad-compact-ml',
    'data-ad-pin-right',
    'data-ad-scroll-x',
  ];

  const SKIP_SELECTOR = [
    'mjx-container',
    '.mjpage',
    '.MathJax',
    '.katex',
    'svg',
    'math',
    'canvas',
    'video',
    'script',
    'style',
    'link',
    '.mq-editable-field',
    '.mq-math-mode',
    '.mq-root-block',
    '.matheditor-wrapper-answer',
    '#coursesMenu',
    '#userMenu',
    '#adminMenu',
    '#contentMenu',
    '.menu',
    'span.tooltip',
    '.tooltipText',
  ].join(',');

  let isReflowing = false;
  let rafId = 0;
  let observer = null;

  function clearNarrowMarkers() {
    if (!document.body) return;
    const sel = AD_ATTRS.map((a) => `[${a}]`).join(',');
    const marked = document.querySelectorAll(sel);
    for (const el of marked) {
      for (const a of AD_ATTRS) el.removeAttribute(a);
      if (el.dataset.adSavedRight !== undefined) {
        el.style.removeProperty('--ad-pin-right');
        delete el.dataset.adSavedRight;
      }
      if (el.dataset.adSavedPadRight !== undefined) {
        el.style.removeProperty('--ad-pad-right');
        delete el.dataset.adSavedPadRight;
      }
    }
  }

  function isSkippedElement(el) {
    if (!el || el.nodeType !== 1) return true;
    const tag = el.tagName;
    if (
      tag === 'HTML' || tag === 'BODY' || tag === 'HEAD' ||
      tag === 'SCRIPT' || tag === 'STYLE' || tag === 'LINK' ||
      tag === 'META' || tag === 'TITLE' || tag === 'BR' || tag === 'HR'
    ) {
      return true;
    }
    if (el.matches(SKIP_SELECTOR) || el.closest(SKIP_SELECTOR)) return true;
    return false;
  }

  function isProgressSegmentCandidate(el) {
    if (!el || el.nodeType !== 1) return false;
    const tag = el.tagName;
    if (tag !== 'DIV' && tag !== 'SPAN' && tag !== 'A' && tag !== 'LI' && tag !== 'TD') return false;
    if ((el.textContent || '').trim().length > 0) return false;
    if (el.querySelector('img, svg, input, button, textarea, select')) return false;
    const r = el.getBoundingClientRect();
    return r.width >= 10 && r.height >= 3 && r.height <= 18;
  }

  function adaptTopProgressBars(vw) {
    if (!document.body) return;
    const all = document.body.querySelectorAll('div, tr, ul, nav, header, section');
    for (const parent of all) {
      if (isSkippedElement(parent)) continue;
      const pr = parent.getBoundingClientRect();
      if (pr.height <= 0 || pr.width <= 0 || pr.top > 130) continue;

      const kids = Array.from(parent.children).filter((c) => {
        const cs = getComputedStyle(c);
        return cs.display !== 'none' && cs.visibility !== 'hidden';
      });
      if (kids.length < 2) continue;

      // Detect a horizontal strip of >= 2 empty bar-segments (e.g. [===][   ][   ][   ][   ])
      const segs = kids.filter(isProgressSegmentCandidate);
      const minSegs = segs.every((s) => s.getBoundingClientRect().width >= 20) ? 2 : 3;
      if (segs.length < minSegs || segs.length < kids.length - 2) continue;

      // Check they lie roughly on the same horizontal row
      const firstTop = segs[0].getBoundingClientRect().top;
      const sameRow = segs.every((s) => Math.abs(s.getBoundingClientRect().top - firstTop) <= 10);
      if (!sameRow) continue;

      parent.setAttribute('data-ad-progress-track', '1');
      for (const seg of segs) {
        seg.setAttribute('data-ad-progress-seg', '1');
      }

      // Also mark the immediate row container holding < [track] > X so icons & track fit inside vw!
      let row = parent.parentElement;
      for (let depth = 0; row && row !== document.body && depth < 3; depth++, row = row.parentElement) {
        if (isSkippedElement(row)) break;
        const rr = row.getBoundingClientRect();
        if (rr.top <= 130 && rr.height <= 90 && rr.height >= 16) {
          if (row.tagName === 'TD') {
            row.setAttribute('data-ad-fit', '1');
            continue;
          }
          if (row.tagName === 'TR') {
            const tbl = row.closest('table');
            if (tbl) tbl.setAttribute('data-ad-fit', '1');
            row.setAttribute('data-ad-progress-row', '1');
            break;
          }
          if (rr.width > vw - 12 || row.children.length >= 2) {
            row.setAttribute('data-ad-progress-row', '1');
            break;
          }
        }
      }
    }
  }

  function adaptOverflowingElements(vw) {
    if (!document.body) return;
    const availW = Math.max(220, vw - 16);
    const compactScreen = vw <= 640;

      // Pass 1: Clamp wide containers, tables, wide table cells, fixed headers, and large left indents
    const candidates = document.body.querySelectorAll(
      'div, section, main, article, header, nav, form, table, td, ul, ol, pre, blockquote'
    );
    for (const el of candidates) {
      if (isSkippedElement(el)) continue;
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden') continue;

      const r = el.getBoundingClientRect();
      if (r.width <= 0 && r.height <= 0) continue;

      const pos = cs.position;
      const declaredW = parseFloat(cs.width) || 0;
      const declaredMinW = parseFloat(cs.minWidth) || 0;

      if (el.tagName === 'TD') {
        if ((r.width > availW * 0.7 || declaredW > availW * 0.7) && el.closest('table[data-ad-fit="1"]')) {
          el.setAttribute('data-ad-fit', '1');
        }
        continue;
      }

      if (pos === 'fixed') {
        if (r.width > vw + 1 || r.right > vw + 1 || declaredW > vw) {
          el.setAttribute('data-ad-fixed-fit', '1');
        }
        continue;
      }

      // Wide data tables with many columns: scroll horizontally inside the table wrapper instead of stretching page
      if (el.tagName === 'TABLE') {
        const firstRow = el.rows && el.rows[0];
        const colCount = firstRow ? firstRow.cells.length : 0;
        const isHeaderOrLayoutTable =
          r.top < 120 ||
          !!el.closest('#topBarContainer, #topBar, #courseHeader, #xpFrame, #leaderboardFrame') ||
          colCount <= 3;

        if (r.width > availW + 2 || declaredW > availW + 2) {
          if (isHeaderOrLayoutTable) {
            el.setAttribute('data-ad-fit', '1');
          } else {
            el.setAttribute('data-ad-scroll-x', '1');
          }
        }
        continue;
      }

      if (r.width > availW + 2 || r.right > vw + 1 || declaredW > availW + 2 || declaredMinW > availW) {
        if (pos !== 'absolute') {
          el.setAttribute('data-ad-fit', '1');
        } else if (r.width > availW + 2) {
          el.setAttribute('data-ad-fit', '1');
        }
      }

      // Reduce excessive desktop padding/margins on narrow panes so cards stay roomy
      if (pos !== 'absolute') {
        const ml = parseFloat(cs.marginLeft) || 0;
        if (compactScreen && ml >= 36 && !el.closest('ol, ul')) {
          el.setAttribute('data-ad-compact-ml', '1');
        }
        const pl = parseFloat(cs.paddingLeft) || 0;
        const pr = parseFloat(cs.paddingRight) || 0;
        if (((compactScreen && (pl >= 32 || pr >= 32)) || pl >= 60 || pr >= 60) && r.width >= availW * 0.65) {
          el.setAttribute('data-ad-compact-pad', '1');
        }
      }
    }

    // Pass 2: Pull back absolutely-positioned right-side icons/controls (?, X, flag, arrows)
    // that were placed with hard pixel `left: 700px` outside the narrow viewport or card!
    // Group by (offsetParent, horizontal band) so icons on different vertical lines (e.g. X in header vs ? in card)
    // don't offset each other!
    const absBands = new Map();
    const absNodes = document.body.querySelectorAll('div, a, button, span, img');
    for (const el of absNodes) {
      if (isSkippedElement(el)) continue;
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden') continue;
      if (cs.position !== 'absolute' && cs.position !== 'fixed') continue;

      const r = el.getBoundingClientRect();
      if (r.width <= 0 || r.height <= 0 || r.width > vw * 0.45) continue;

      const parent = el.offsetParent || document.body;
      const pr = parent === document.body
        ? { left: 0, right: vw, width: vw }
        : parent.getBoundingClientRect();
      const limitRight = Math.min(vw, pr.right) - 2;

      if (r.right > limitRight) {
        let parentBands = absBands.get(parent);
        if (!parentBands) {
          parentBands = new Map();
          absBands.set(parent, parentBands);
        }
        const band = Math.round(r.top / 28);
        let list = parentBands.get(band);
        if (!list) {
          list = [];
          parentBands.set(band, list);
        }
        list.push({ el, rect: r });
      }
    }

    for (const [, parentBands] of absBands) {
      for (const [, items] of parentBands) {
        // Sort rightmost first so multiple sibling icons on the same row stay cleanly separated
        items.sort((a, b) => b.rect.right - a.rect.right);
        let nextRight = 10;
        for (const item of items) {
          item.el.setAttribute('data-ad-pin-right', '1');
          item.el.dataset.adSavedRight = '1';
          item.el.style.setProperty('--ad-pin-right', `${nextRight}px`);
          nextRight += Math.ceil(item.rect.width) + 8;
        }
      }
    }

    // Pass 3: If a top progress row sits on the same band as an external absolute/fixed close button (e.g. X on the right),
    // reserve clean trailing padding so `>` never collides with `X`!
    const progressRows = document.body.querySelectorAll('[data-ad-progress-row="1"]');
    for (const row of progressRows) {
      const rr = row.getBoundingClientRect();
      let maxRightObstacle = 0;
      for (const el of absNodes) {
        if (isSkippedElement(el) || row.contains(el) || el.contains(row)) continue;
        const cs = getComputedStyle(el);
        if (cs.display === 'none' || cs.visibility === 'hidden') continue;
        if (cs.position !== 'absolute' && cs.position !== 'fixed') continue;
        const er = el.getBoundingClientRect();
        if (er.width <= 0 || er.height <= 0 || er.width > 80) continue;
        const overlapsY = er.bottom > rr.top - 6 && er.top < rr.bottom + 6;
        const onRightSide = er.left > vw * 0.6;
        if (overlapsY && onRightSide) {
          maxRightObstacle = Math.max(maxRightObstacle, Math.ceil(vw - er.left) + 8);
        }
      }
      if (maxRightObstacle > 0) {
        row.dataset.adSavedPadRight = '1';
        row.style.setProperty('--ad-pad-right', `${maxRightObstacle}px`);
      }
    }

    // Pass 4: Keep visible popup menus (.menu) clamped within BOTH left and right viewport bounds [8, vw - 8]!
    const menus = document.body.querySelectorAll('div.menu');
    for (const m of menus) {
      const cs = getComputedStyle(m);
      if (cs.display === 'none' || cs.visibility === 'hidden') continue;
      const r = m.getBoundingClientRect();
      if (r.width <= 0 || r.height <= 0) continue;
      if (r.right > vw - 8 || r.left < 8) {
        const parent = m.offsetParent || document.body;
        const pr = parent === document.body
          ? { left: 0, right: vw, width: vw }
          : parent.getBoundingClientRect();
        // Target left in viewport: clamp so menu stays inside [8, vw - 8]
        const clampedWidth = Math.min(r.width, vw - 16);
        const targetRightInVP = Math.max(8 + clampedWidth, Math.min(vw - 8, r.right));
        const rightFromParent = Math.round(pr.right - targetRightInVP);
        m.setAttribute('data-ad-pin-right', '1');
        m.dataset.adSavedRight = '1';
        m.style.setProperty('--ad-pin-right', `${rightFromParent}px`);
      }
    }

    // Ensure page never stays horizontally scrolled off to the right after clamping
    if (window.scrollX > 0) {
      window.scrollTo(0, window.scrollY);
    }
  }

  function runNarrowReflow() {
    rafId = 0;
    if (isReflowing || !document.body) return;
    isReflowing = true;
    try {
      updatePageKind();
      const vw = Math.floor(root.clientWidth || window.innerWidth || 0);
      const isLogin = root.dataset.adPage === 'login';

      if (vw <= 0 || vw > NARROW_BREAKPOINT || isLogin) {
        clearNarrowMarkers();
        root.removeAttribute('data-ad-narrow');
        return;
      }

      root.setAttribute('data-ad-narrow', vw <= 560 ? 'compact' : 'medium');
      // Re-evaluate cleanly so shrinking/widening never gets stuck on stale markers
      clearNarrowMarkers();
      adaptTopProgressBars(vw);
      adaptOverflowingElements(vw);
      // Run progress bar pass once more after outer wrappers shrink so segments settle cleanly
      adaptTopProgressBars(vw);
    } finally {
      // Drain our own DOM/style mutations synchronously so MutationObserver NEVER loops every frame!
      if (observer) {
        try { observer.takeRecords(); } catch {}
      }
      isReflowing = false;
    }
  }

  function scheduleReflow() {
    if (isReflowing || rafId) return;
    rafId = requestAnimationFrame(runNarrowReflow);
  }

  // Expose hook for tests & live inspection
  window.__adReflow = runNarrowReflow;

  function bootReflowEngine() {
    scheduleReflow();

    if (typeof ResizeObserver !== 'undefined') {
      const ro = new ResizeObserver(() => scheduleReflow());
      ro.observe(root);
    }
    window.addEventListener('resize', scheduleReflow, { passive: true });
    window.addEventListener('load', scheduleReflow, { passive: true });

    if (document.body) {
      observer = new MutationObserver((mutations) => {
        if (isReflowing) return;
        for (const m of mutations) {
          if (m.type === 'attributes' && m.attributeName && m.attributeName.startsWith('data-ad-')) {
            continue;
          }
          scheduleReflow();
          return;
        }
      });
      observer.observe(document.body, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['style', 'class'],
      });
    }

    // Track SPA route updates
    for (const fnName of ['pushState', 'replaceState']) {
      const orig = history[fnName];
      if (typeof orig === 'function') {
        history[fnName] = function (...args) {
          const res = orig.apply(this, args);
          updatePageKind();
          scheduleReflow();
          return res;
        };
      }
    }
    window.addEventListener('popstate', () => {
      updatePageKind();
      scheduleReflow();
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', bootReflowEngine, { once: true });
  } else {
    bootReflowEngine();
  }
})();
