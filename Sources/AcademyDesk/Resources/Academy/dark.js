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
    'data-ad-learn-popup',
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
      if (el.dataset.adSavedPopup !== undefined) {
        el.style.removeProperty('--ad-popup-left');
        el.style.removeProperty('--ad-popup-top');
        el.style.removeProperty('--ad-popup-max-h');
        delete el.dataset.adSavedPopup;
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

    // Pass 5: On narrow /learn, keep Math Academy's hover popups (course progress / outline)
    // anchored directly beside the hovered #sidebar card instead of flying up to desktop top-right coordinates!
    if (root.dataset.adPage === 'learn' && lastHoveredSidebarEl && lastHoveredSidebarEl.isConnected) {
      const cardRect = lastHoveredSidebarEl.getBoundingClientRect();
      const vh = window.innerHeight || 700;
      const candidates = document.body.querySelectorAll('div');
      for (const el of candidates) {
        if (el.id === 'topBarContainer' || el.id === 'topBar' || el.id === 'container' || el.id === 'wrap') continue;
        if (el.matches('div.menu, #userMenu, #coursesMenu, #adminMenu, #contentMenu')) continue;
        const cs = getComputedStyle(el);
        if (cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0') continue;
        if (cs.position !== 'absolute' && cs.position !== 'fixed') continue;
        const z = parseInt(cs.zIndex, 10) || 0;
        const hasShadow = cs.boxShadow && cs.boxShadow !== 'none';
        if (z < 1 && !hasShadow) continue;
        const r = el.getBoundingClientRect();
        if (r.width < 160 || r.height < 60) continue;
        if (el.contains(lastHoveredSidebarEl)) continue;

        const popupW = Math.min(r.width, vw - 16);
        const spaceAbove = Math.max(0, cardRect.top - 16);
        const spaceBelow = Math.max(0, vh - cardRect.bottom - 16);
        let topPx = 8;
        let maxH = Math.max(160, vh - 24);
        if (spaceAbove >= Math.min(r.height, 220) || spaceAbove >= spaceBelow) {
          maxH = Math.max(140, spaceAbove);
          const actualH = Math.min(r.height, maxH);
          topPx = Math.max(8, Math.round(cardRect.top - actualH - 8));
        } else {
          maxH = Math.max(140, spaceBelow);
          topPx = Math.max(8, Math.min(vh - 148, Math.round(cardRect.bottom + 8)));
        }
        const leftPx = Math.max(8, Math.min(vw - popupW - 8, Math.round(cardRect.left)));
        el.setAttribute('data-ad-learn-popup', '1');
        el.dataset.adSavedPopup = '1';
        el.style.setProperty('--ad-popup-left', `${leftPx}px`);
        el.style.setProperty('--ad-popup-top', `${topPx}px`);
        el.style.setProperty('--ad-popup-max-h', `${Math.round(maxH)}px`);
      }
    }

    // Ensure page never stays horizontally scrolled off to the right after clamping
    if (window.scrollX > 0) {
      window.scrollTo(0, window.scrollY);
    }
  }

  let lastHoveredSidebarEl = null;

  // ============================================================================
  // Passive /learn DOM Progress Extractor (ZERO network/API requests!)
  // Reads daily XP, course progress, pace, and chapter list directly from loaded DOM.
  // ============================================================================
  let progressTimer = 0;
  let lastProgressJSON = '';

  function parseCleanInt(str) {
    if (!str) return null;
    const digits = String(str).replace(/[^\d]/g, '');
    if (!digits) return null;
    const n = parseInt(digits, 10);
    return Number.isFinite(n) ? n : null;
  }

  function formatCourseTitle(raw) {
    const t = String(raw || '').replace(/\s+/g, ' ').trim();
    if (!t) return null;
    const letters = t.replace(/[^A-Za-zА-Яа-яЁё]/g, '');
    if (letters.length >= 6 && letters === letters.toUpperCase()) {
      const lower = t.toLowerCase();
      const titled = lower.charAt(0).toUpperCase() + lower.slice(1);
      return titled.replace(/\b(i{1,3}|iv|v|vi)\b/gi, (m) => m.toUpperCase());
    }
    return t;
  }

  function parseLearnProgressDOM() {
    if (root.dataset.adPage !== 'learn' || !document.body) return null;

    const data = {};

    // 1. Course header (#courseFrame / #courseHeader / #estimatedCompletion)
    const courseHeader = document.getElementById('courseHeader') || document.getElementById('courseFrame');
    if (courseHeader) {
      const headerText = (courseHeader.textContent || '').replace(/\s+/g, ' ').trim();
      const pctMatch = headerText.match(/(\d{1,3})\s*%/);
      if (pctMatch) {
        data.coursePercent = Math.max(0, Math.min(100, parseInt(pctMatch[1], 10)));
      }
      const titleCandidates = [];
      for (const el of courseHeader.querySelectorAll('div, span, td, a, h1, h2, h3')) {
        if (el.children.length > 0) continue;
        const txt = (el.textContent || '').replace(/\s+/g, ' ').trim();
        if (txt.length >= 4 && !/^\d{1,3}\s*%$/.test(txt) && !/estimated|ожидаем|progress|прогресс/i.test(txt)) {
          titleCandidates.push(txt);
        }
      }
      if (titleCandidates.length > 0) {
        titleCandidates.sort((a, b) => b.length - a.length);
        data.courseName = formatCourseTitle(titleCandidates[0]);
      }
    }

    const estEl = document.getElementById('estimatedCompletion');
    if (estEl) {
      const estRaw = (estEl.textContent || '').replace(/\s+/g, ' ').trim();
      const cleaned = estRaw
        .replace(/^(?:estimated\s+completion|ожидаемое\s+завершение)\s*[—–\-:]?\s*/i, '')
        .trim();
      if (cleaned) data.estimatedCompletionText = cleaned;
    }

    // 2. Key-value table rows across DOM (including hidden course progress popup!)
    for (const tr of document.querySelectorAll('tr')) {
      const cells = tr.querySelectorAll('td, th');
      if (cells.length < 2) continue;
      const k = (cells[0].textContent || '').replace(/\s+/g, ' ').trim().toLowerCase();
      const v = (cells[1].textContent || '').replace(/\s+/g, ' ').trim();
      if (!k || !v) continue;

      if (/^(progress|прогресс)(?:$|[\s:])/.test(k)) {
        const m = v.match(/(\d{1,3})\s*%/);
        if (m && data.coursePercent == null) data.coursePercent = parseInt(m[1], 10);
      } else if (/^(remaining|осталось)(?:$|[\s:])/.test(k)) {
        const n = parseCleanInt(v);
        if (n != null) data.remainingXP = n;
      } else if (/^(start\s*date|дата\s*начала)(?:$|[\s:])/.test(k)) {
        data.startDateText = v;
      } else if (/^(end\s*date|completion\s*date|дата\s*окончания)(?:$|[\s:])/.test(k)) {
        if (v !== '-' && v !== '—') data.endDateText = v;
      } else if (/^(total|всего)(?:$|[\s:])/.test(k)) {
        const n = parseCleanInt(v);
        if (n != null) data.totalXP = n;
      } else if (/^(pace|темп)(?:$|[\s:])/.test(k)) {
        data.paceText = v;
      } else if (/(daily\s*goal|дневная\s*цель|цель\s*на\s*день)/i.test(k)) {
        const n = parseCleanInt(v);
        if (n != null && n > 0) data.dailyGoalXP = n;
      }
    }

    // 3. #xpFrame: total XP, daily XP fraction (X / Y XP), streak
    const xpFrame = document.getElementById('xpFrame') || document.getElementById('sidebar');
    if (xpFrame) {
      const xpText = (xpFrame.textContent || '').replace(/\s+/g, ' ').trim();
      const fracMatch = xpText.match(/(\d{1,4})\s*\/\s*(\d{1,4})\s*XP/i);
      if (fracMatch) {
        data.todayXP = parseInt(fracMatch[1], 10);
        data.dailyGoalXP = parseInt(fracMatch[2], 10);
      }
      if (data.totalXP == null) {
        const totalMatch = xpText.match(/(?:total\s+earned|всего\s+заработано)\s*[:\-]?\s*([\d\s,]+)\s*XP/i);
        if (totalMatch) {
          const n = parseCleanInt(totalMatch[1]);
          if (n != null) data.totalXP = n;
        }
      }
      const streakMatch = xpText.match(/(\d{1,4})\s*(?:day\s+streak|days?\s+in\s+a\s+row|дн(?:ей|я)?\s+подряд)/i);
      if (streakMatch) {
        data.streakDays = parseInt(streakMatch[1], 10);
      }
    }

    // 4. Passive read of already-loaded inline <script> config vars if daily goal/XP isn't in visible text
    if (data.dailyGoalXP == null || data.todayXP == null) {
      for (const sc of document.querySelectorAll('script:not([src])')) {
        const txt = sc.textContent || '';
        if (txt.length > 200000) continue;
        if (data.dailyGoalXP == null) {
          const gm = txt.match(/\b(?:daily(?:Xp)?Goal|xpGoal|goalXp|dailyGoalXp)\s*[:=]\s*(\d{1,4})\b/i);
          if (gm) {
            const g = parseInt(gm[1], 10);
            if (g > 0 && g <= 2000) data.dailyGoalXP = g;
          }
        }
        if (data.todayXP == null) {
          const tm = txt.match(/\b(?:today(?:Xp)?|xpToday|dailyXpEarned|earnedToday)\s*[:=]\s*(\d{1,4})\b/i);
          if (tm) {
            const t = parseInt(tm[1], 10);
            if (t >= 0 && t <= 5000) data.todayXP = t;
          }
        }
      }
    }

    // 5. #completedTasks: count today's solved tasks & sum today's XP as exact fallback!
    const completedRoot = document.getElementById('completedTasks');
    if (completedRoot) {
      let inTodaySection = false;
      let sawAnyDateHeader = false;
      let todaySum = 0;
      let todayCount = 0;
      const children = completedRoot.querySelectorAll('.completedTasksDate, .taskCompleted');
      for (const node of children) {
        if (node.classList.contains('completedTasksDate')) {
          sawAnyDateHeader = true;
          const label = (node.textContent || '').replace(/\s+/g, ' ').trim().toLowerCase();
          inTodaySection = /(?:^|[\s,(])(today|сегодня)(?:$|[\s,:)!])/.test(label);
        } else if (inTodaySection && node.classList.contains('taskCompleted')) {
          todayCount++;
          const txt = (node.textContent || '').replace(/\s+/g, ' ');
          const xpMatch = txt.match(/(\d{1,3})\s*XP\b/i);
          if (xpMatch) todaySum += parseInt(xpMatch[1], 10);
        }
      }
      if (sawAnyDateHeader) {
        data.todayTasksCount = todayCount;
        if (data.todayXP == null) {
          data.todayXP = todaySum;
        }
      }
    }

    // 6. Related/prerequisite courses + curriculum chapters (works even while popup is display:none!)
    const related = [];
    const seenRelated = new Set();
    const chapters = [];
    const seenChapters = new Set();
    const mainCourseNorm = (data.courseName || '').toLowerCase();

    for (const el of document.body.querySelectorAll('div, li, tr')) {
      if (el.closest('#incompleteTasks, #completedTasks, #topBarContainer')) continue;
      const rawTxt = (el.textContent || '').replace(/\s+/g, ' ').trim();
      if (rawTxt.length < 5 || rawTxt.length > 140) continue;

      const chapMatch = rawTxt.match(/^(\d{1,2}\.\s+[^\n]{2,110})$/);
      if (chapMatch && el.querySelectorAll('div, li').length <= 6) {
        const title = chapMatch[1].trim();
        if (!seenChapters.has(title)) {
          let progress = 0;
          const barCandidates = [
            ...el.querySelectorAll('[style*="width"]'),
            ...(el.nextElementSibling ? el.nextElementSibling.querySelectorAll('[style*="width"]') : []),
          ];
          for (const bar of barCandidates) {
            const sw = (bar.style && bar.style.width) || '';
            const pctM = sw.match(/^([\d.]+)%$/);
            if (pctM) {
              const p = parseFloat(pctM[1]) / 100.0;
              if (p >= 0 && p <= 1) {
                progress = Math.max(progress, p);
                continue;
              }
            }
            const pxM = sw.match(/^([\d.]+)px$/);
            if (pxM && bar.parentElement) {
              const parentW = parseFloat((bar.parentElement.style && bar.parentElement.style.width) || '') ||
                bar.parentElement.getBoundingClientRect().width;
              if (parentW > 20) {
                const p = parseFloat(pxM[1]) / parentW;
                if (p >= 0 && p <= 1.05) progress = Math.max(progress, Math.min(1, p));
              }
            }
          }
          const hasChildChapter = Array.from(el.children).some((ch) =>
            /^\d{1,2}\.\s+/.test((ch.textContent || '').trim())
          );
          if (!hasChildChapter) {
            seenChapters.add(title);
            chapters.push({ title, progress: Math.round(progress * 1000) / 1000 });
          }
        }
        continue;
      }

      if (el.children.length >= 1 && el.children.length <= 4 && !el.closest('#courseHeader')) {
        const joinedChildren = Array.from(el.children)
          .map((ch) => (ch.textContent || '').replace(/\s+/g, ' ').trim())
          .filter(Boolean)
          .join(' ');
        const candidateTxt = joinedChildren || rawTxt;
        const relMatch = candidateTxt.match(/^([A-Za-zА-Яа-яЁё0-9\s\-–—:]{5,72}?)\s+(\d{1,3})\s*%$/);
        if (relMatch) {
          const formatted = formatCourseTitle(relMatch[1]);
          const pct = parseInt(relMatch[2], 10);
          if (
            formatted &&
            pct >= 0 &&
            pct <= 100 &&
            formatted.toLowerCase() !== mainCourseNorm &&
            !/^(прогресс|progress|всего|total|осталось|remaining)/i.test(formatted) &&
            !seenRelated.has(formatted.toLowerCase())
          ) {
            seenRelated.add(formatted.toLowerCase());
            related.push({ name: formatted, percent: pct });
          }
        }
      }
    }

    if (related.length > 0) data.relatedCourses = related.slice(0, 8);
    if (chapters.length > 0) data.chapters = chapters.slice(0, 40);

    const hasData =
      data.todayXP != null ||
      data.dailyGoalXP != null ||
      data.coursePercent != null ||
      data.totalXP != null ||
      !!data.courseName ||
      chapters.length > 0;
    return hasData ? data : null;
  }

  function emitLearnProgressIfChanged() {
    progressTimer = 0;
    const parsed = parseLearnProgressDOM();
    if (!parsed) return;
    const json = JSON.stringify(parsed);
    if (json === lastProgressJSON) return;
    lastProgressJSON = json;
    try {
      window.webkit?.messageHandlers?.ma?.postMessage({ type: 'studyProgress', data: parsed });
    } catch {}
  }

  function scheduleProgressParse() {
    if (root.dataset.adPage !== 'learn') return;
    if (progressTimer) clearTimeout(progressTimer);
    progressTimer = setTimeout(emitLearnProgressIfChanged, 260);
  }

  window.__adParseProgress = parseLearnProgressDOM;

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
    scheduleProgressParse();

    if (typeof ResizeObserver !== 'undefined') {
      const ro = new ResizeObserver(() => scheduleReflow());
      ro.observe(root);
    }
    window.addEventListener('resize', scheduleReflow, { passive: true });
    window.addEventListener('load', () => {
      scheduleReflow();
      scheduleProgressParse();
    }, { passive: true });

    // Track hovered #sidebar card on /learn so hover popups anchor right beside it on narrow screens
    document.addEventListener('mouseover', (e) => {
      if (root.dataset.adPage !== 'learn') return;
      const t = e.target && e.target.nodeType === 1 ? e.target : null;
      const card = t && t.closest ? t.closest('#courseFrame, #courseHeader, #estimatedCompletion, #xpFrame, #sidebar .sidebarFrame') : null;
      if (card) {
        lastHoveredSidebarEl = card;
        scheduleReflow();
      }
    }, { passive: true, capture: true });

    if (document.body) {
      observer = new MutationObserver((mutations) => {
        if (isReflowing) return;
        for (const m of mutations) {
          if (m.type === 'attributes' && m.attributeName && m.attributeName.startsWith('data-ad-')) {
            continue;
          }
          scheduleReflow();
          scheduleProgressParse();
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
          scheduleProgressParse();
          return res;
        };
      }
    }
    window.addEventListener('popstate', () => {
      updatePageKind();
      scheduleReflow();
      scheduleProgressParse();
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', bootReflowEngine, { once: true });
  } else {
    bootReflowEngine();
  }
})();
