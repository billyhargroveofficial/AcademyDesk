import AppKit
import WebKit

/// Universal 120Hz/display-synced smooth scroll engine injected into ALL `WKWebView`s
/// (MathAcademy left/right tabs, ChatGPT, Gemini, and popup windows).
///
/// Design:
/// - Trackpad / Magic Mouse (`event.hasPreciseScrollingDeltas == true`) passes natively straight to WebKit
///   (preserving native macOS rubber-banding & ProMotion momentum) and immediately cancels any active wheel glide.
/// - Discrete mouse wheel (`event.hasPreciseScrollingDeltas == false`) is intercepted in AppKit and fed into
///   this page-side `requestAnimationFrame` critically-damped exponential smoother (zero per-frame IPC!).
/// - Pierces open Shadow DOM (for Gemini `<infinite-scroller>` / Web Components) and chains across nested
///   scrollable containers (ChatGPT threads, code blocks, `<textarea>`, wide MathJax formulas, and `window`).
@MainActor
enum WebSmoothScroll {
    /// Content world-agnostic JS installed at `.atDocumentStart` in the default `.page` world so
    /// `evaluateJavaScript` from native scroll handlers can always call `window.__adSmoothWheel` directly.
    static let scriptSource: String = #"""
    (function() {
      if (window.__adSmoothScrollInstalled) return;
      window.__adSmoothScrollInstalled = true;

      const MAX_REM = 640;
      const DAMPING = 15.0; // Reaches ~92% in ~165ms, crisp start + short clean tail on 60/120Hz
      const STOP_EPS = 0.4;
      const MAX_GLIDE_MS = 900; // Hard watchdog: glide can NEVER run away past 900ms after last wheel tick

      let activeTarget = null;
      let remX = 0;
      let remY = 0;
      let fracX = 0;
      let fracY = 0;
      let rafId = 0;
      let fallbackTimerId = 0;
      let lastTs = 0;
      let lastInputTs = 0;
      let ticksSinceInput = 0;
      let lastClientX = 0;
      let lastClientY = 0;
      let lastExpectedY = null;
      let lastExpectedX = null;

      function isReducedMotion() {
        return !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
      }

      function isBodyIndependentScroller() {
        const body = document.body;
        if (!body || document.scrollingElement === body) return false;
        const cs = getComputedStyle(body);
        const ovY = cs.overflowY;
        const ovX = cs.overflowX;
        const scrollableY = (ovY === 'auto' || ovY === 'scroll' || ovY === 'overlay') && (body.scrollHeight > body.clientHeight + 1);
        const scrollableX = (ovX === 'auto' || ovX === 'scroll' || ovX === 'overlay') && (body.scrollWidth > body.clientWidth + 1);
        return scrollableY || scrollableX;
      }

      function isDocScrollEl(el) {
        if (!el || el === window || el === document.documentElement) return true;
        if (el === document.body) return !isBodyIndependentScroller();
        return false;
      }

      function getScrollPos(el) {
        if (isDocScrollEl(el)) {
          const se = document.scrollingElement || document.documentElement || document.body;
          return {
            isDoc: true,
            x: typeof window.scrollX === 'number' ? window.scrollX : (se ? se.scrollLeft : 0),
            y: typeof window.scrollY === 'number' ? window.scrollY : (se ? se.scrollTop : 0)
          };
        }
        return {
          isDoc: false,
          x: el.scrollLeft || 0,
          y: el.scrollTop || 0
        };
      }

      function getScrollMetrics(el) {
        if (isDocScrollEl(el)) {
          const se = document.scrollingElement || document.documentElement || document.body;
          const pos = getScrollPos(el);
          const vw = (se && se.clientWidth) ? se.clientWidth : (window.innerWidth || 0);
          const vh = (se && se.clientHeight) ? se.clientHeight : (window.innerHeight || 0);
          return {
            isDoc: true,
            node: se,
            scrollLeft: pos.x,
            scrollTop: pos.y,
            maxLeft: Math.max(0, (se ? se.scrollWidth : 0) - vw),
            maxTop: Math.max(0, (se ? se.scrollHeight : 0) - vh)
          };
        }
        return {
          isDoc: false,
          node: el,
          scrollLeft: el.scrollLeft || 0,
          scrollTop: el.scrollTop || 0,
          maxLeft: Math.max(0, el.scrollWidth - el.clientWidth),
          maxTop: Math.max(0, el.scrollHeight - el.clientHeight)
        };
      }

      function canScrollAxis(el, axis, delta) {
        if (Math.abs(delta) < 0.01) return false;
        const m = getScrollMetrics(el);
        if (!m.isDoc) {
          const cs = getComputedStyle(el);
          const ov = axis === 'x' ? cs.overflowX : cs.overflowY;
          if (ov !== 'auto' && ov !== 'scroll' && ov !== 'overlay') return false;
        }
        if (axis === 'x') {
          if (delta < 0) return m.scrollLeft > 0.5;
          return m.maxLeft > 1 && m.scrollLeft < m.maxLeft - 0.5;
        } else {
          if (delta < 0) return m.scrollTop > 0.5;
          return m.maxTop > 1 && m.scrollTop < m.maxTop - 0.5;
        }
      }

      function deepElementFromPoint(x, y) {
        let root = document;
        let el = root.elementFromPoint ? root.elementFromPoint(x, y) : null;
        let guard = 0;
        while (el && el.shadowRoot && el.shadowRoot.elementFromPoint && guard < 12) {
          const inner = el.shadowRoot.elementFromPoint(x, y);
          if (!inner || inner === el) break;
          el = inner;
          guard++;
        }
        return el;
      }

      function nextComposedParent(node) {
        if (!node) return null;
        if (node.assignedSlot) return node.assignedSlot;
        if (node.parentElement) return node.parentElement;
        const root = node.getRootNode ? node.getRootNode() : null;
        if (root && root.host) return root.host;
        return null;
      }

      function findScrollableTarget(x, y, dx, dy) {
        const dominantAxis = Math.abs(dx) > Math.abs(dy) ? 'x' : 'y';
        const dominantDelta = dominantAxis === 'x' ? dx : dy;
        let cur = deepElementFromPoint(x, y);
        let guard = 0;
        while (cur && !isDocScrollEl(cur) && guard < 40) {
          if (cur.nodeType === 1 && canScrollAxis(cur, dominantAxis, dominantDelta)) {
            return cur;
          }
          cur = nextComposedParent(cur);
          guard++;
        }
        // Fallback: check secondary axis inside Shadow DOM / inner containers
        cur = deepElementFromPoint(x, y);
        guard = 0;
        const otherAxis = dominantAxis === 'x' ? 'y' : 'x';
        const otherDelta = otherAxis === 'x' ? dx : dy;
        if (Math.abs(otherDelta) > 0.5) {
          while (cur && !isDocScrollEl(cur) && guard < 40) {
            if (cur.nodeType === 1 && canScrollAxis(cur, otherAxis, otherDelta)) {
              return cur;
            }
            cur = nextComposedParent(cur);
            guard++;
          }
        }
        // If document.body is an independent scroller and window cannot scroll on dominant axis, route to body!
        if (isBodyIndependentScroller() && !canScrollAxis(window, dominantAxis, dominantDelta)) {
          return document.body;
        }
        return window;
      }

      function applyScrollDelta(el, sx, sy) {
        if (!sx && !sy) return { movedX: false, movedY: false, posX: 0, posY: 0 };
        const before = getScrollPos(el);
        if (before.isDoc) {
          window.scrollBy({ left: sx, top: sy, behavior: 'instant' });
        } else {
          if (typeof el.scrollBy === 'function') {
            el.scrollBy({ left: sx, top: sy, behavior: 'instant' });
          } else {
            el.scrollLeft = before.x + sx;
            el.scrollTop = before.y + sy;
          }
        }
        const after = getScrollPos(el);
        return {
          movedX: Math.abs(after.x - before.x) > 0.01,
          movedY: Math.abs(after.y - before.y) > 0.01,
          posX: after.x,
          posY: after.y
        };
      }

      function cancelSmooth() {
        if (rafId) {
          cancelAnimationFrame(rafId);
          rafId = 0;
        }
        if (fallbackTimerId) {
          clearTimeout(fallbackTimerId);
          fallbackTimerId = 0;
        }
        remX = 0;
        remY = 0;
        fracX = 0;
        fracY = 0;
        lastTs = 0;
        lastInputTs = 0;
        ticksSinceInput = 0;
        lastExpectedX = null;
        lastExpectedY = null;
        activeTarget = null;
      }

      function scheduleNextFrame() {
        if (rafId) return;
        rafId = requestAnimationFrame(tick);
        if (!fallbackTimerId) {
          fallbackTimerId = setTimeout(function() {
            fallbackTimerId = 0;
            if (rafId) {
              cancelAnimationFrame(rafId);
              rafId = 0;
              tick(performance.now());
            }
          }, 34);
        }
      }

      function tick(ts) {
        rafId = 0;
        if (fallbackTimerId) {
          clearTimeout(fallbackTimerId);
          fallbackTimerId = 0;
        }
        if (!activeTarget || (activeTarget !== window && !activeTarget.isConnected)) {
          cancelSmooth();
          return;
        }

        const now = performance.now();
        if (ticksSinceInput > 0 && lastInputTs && (now - lastInputTs) > MAX_GLIDE_MS) {
          cancelSmooth();
          return;
        }
        ticksSinceInput++;

        // If user dragged scrollbar or page jumped externally since last frame, cancel glide immediately
        const currentPos = getScrollPos(activeTarget);
        if (lastExpectedY !== null && Math.abs(currentPos.y - lastExpectedY) > 24) {
          cancelSmooth();
          return;
        }
        if (lastExpectedX !== null && Math.abs(currentPos.x - lastExpectedX) > 24) {
          cancelSmooth();
          return;
        }

        const dt = lastTs ? Math.min(0.12, Math.max(0.001, (ts - lastTs) / 1000)) : (1 / 120);
        lastTs = ts;

        const factor = 1 - Math.exp(-dt * DAMPING);
        const stepX = Math.abs(remX) <= STOP_EPS ? remX : remX * factor;
        const stepY = Math.abs(remY) <= STOP_EPS ? remY : remY * factor;

        remX -= stepX;
        remY -= stepY;

        fracX += stepX;
        fracY += stepY;

        // Quantize to whole CSS pixels (WebKit floors sub-pixel scrollBy/scrollTo deltas on macOS!)
        // while keeping sub-pixel remainder in fracX/fracY so zero distance is lost.
        const applyX = Math.abs(remX) <= STOP_EPS ? Math.round(fracX) : Math.trunc(fracX);
        const applyY = Math.abs(remY) <= STOP_EPS ? Math.round(fracY) : Math.trunc(fracY);
        fracX -= applyX;
        fracY -= applyY;

        if (applyX !== 0 || applyY !== 0) {
          let res = applyScrollDelta(activeTarget, applyX, applyY);

          // Scroll chaining: if active container couldn't move >= 1px in requested direction, hand off to parent or stop immediately!
          const blockedY = applyY !== 0 && !res.movedY;
          const blockedX = applyX !== 0 && !res.movedX;
          if (blockedY || blockedX) {
            const next = findScrollableTarget(lastClientX, lastClientY, blockedX ? (remX + applyX) : 0, blockedY ? (remY + applyY) : 0);
            if (next && next !== activeTarget) {
              activeTarget = next;
              res = applyScrollDelta(activeTarget, blockedX ? applyX : 0, blockedY ? applyY : 0);
              if (blockedX && !res.movedX) { remX = 0; fracX = 0; }
              if (blockedY && !res.movedY) { remY = 0; fracY = 0; }
            } else {
              if (blockedX) { remX = 0; fracX = 0; }
              if (blockedY) { remY = 0; fracY = 0; }
            }
          }
          lastExpectedX = res.posX;
          lastExpectedY = res.posY;
        }

        if (Math.hypot(remX, remY) > STOP_EPS || Math.abs(fracX) >= 1 || Math.abs(fracY) >= 1) {
          scheduleNextFrame();
        } else {
          cancelSmooth();
        }
      }

      window.__adSmoothWheel = function(clientX, clientY, dx, dy) {
        if (!Number.isFinite(dx) || !Number.isFinite(dy)) return;
        lastClientX = clientX;
        lastClientY = clientY;
        lastInputTs = performance.now();
        ticksSinceInput = 0;
        lastExpectedX = null;
        lastExpectedY = null;

        const target = findScrollableTarget(clientX, clientY, dx, dy);

        if (isReducedMotion()) {
          cancelSmooth();
          applyScrollDelta(target, Math.round(dx), Math.round(dy));
          return;
        }

        // Switching scroll containers or reversing direction resets opposing residual glide immediately
        if (activeTarget !== target) {
          remX = 0;
          remY = 0;
          fracX = 0;
          fracY = 0;
          lastExpectedX = null;
          lastExpectedY = null;
          activeTarget = target;
        } else {
          if (dx !== 0 && remX !== 0 && Math.sign(dx) !== Math.sign(remX)) {
            remX = 0;
            fracX = 0;
          }
          if (dy !== 0 && remY !== 0 && Math.sign(dy) !== Math.sign(remY)) {
            remY = 0;
            fracY = 0;
          }
        }

        remX = Math.max(-MAX_REM, Math.min(MAX_REM, remX + dx));
        remY = Math.max(-MAX_REM, Math.min(MAX_REM, remY + dy));

        if (!rafId) {
          lastTs = 0;
          scheduleNextFrame();
        }
      };

      window.__adDirectScroll = function(clientX, clientY, dx, dy) {
        if (!Number.isFinite(dx) || !Number.isFinite(dy)) return;
        cancelSmooth();
        const target = findScrollableTarget(clientX, clientY, dx, dy);
        applyScrollDelta(target, dx, dy);
      };

      window.__adCancelSmoothScroll = cancelSmooth;

      // Cancel wheel glide immediately when user interacts directly (scrollbar drag, keyboard scroll, selection)
      window.addEventListener('pointerdown', cancelSmooth, { passive: true, capture: true });
      window.addEventListener('mousedown', cancelSmooth, { passive: true, capture: true });
      window.addEventListener('keydown', function(e) {
        if (e.key === 'ArrowUp' || e.key === 'ArrowDown' || e.key === 'PageUp' || e.key === 'PageDown' || e.key === 'Home' || e.key === 'End' || e.key === ' ') {
          cancelSmooth();
        }
      }, { passive: true, capture: true });
    })();
    """#

    static func makeUserScript() -> WKUserScript {
        WKUserScript(
            source: scriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }

    static func install(into ucc: WKUserContentController) {
        let marker = "__adSmoothScrollInstalled"
        if ucc.userScripts.contains(where: { $0.source.contains(marker) }) {
            return
        }
        ucc.addUserScript(makeUserScript())
    }

    /// Converts an AppKit window point into CSS viewport coordinates inside `webView`.
    static func cssViewportPoint(in webView: WKWebView, windowPoint: NSPoint) -> CGPoint {
        let local = webView.convert(windowPoint, from: nil)
        let yTopDown = webView.isFlipped ? local.y : (webView.bounds.height - local.y)
        let zoom = max(0.25, webView.pageZoom)
        return CGPoint(x: local.x / zoom, y: yTopDown / zoom)
    }

    /// Dispatches a smooth mouse-wheel impulse into `webView` (in CSS pixels; `+dy` scrolls DOWN).
    /// Falls back directly to `window.scrollBy` if the user script hasn't booted on the page yet so scrolling NEVER deadlocks!
    static func dispatchSmoothWheel(to webView: WKWebView, windowPoint: NSPoint, domDX: Double, domDY: Double) {
        let pt = cssViewportPoint(in: webView, windowPoint: windowPoint)
        let js = String(
            format: "if (window.__adSmoothWheel) { window.__adSmoothWheel(%.2f, %.2f, %.2f, %.2f); } else { window.scrollBy(%.2f, %.2f); }",
            Double(pt.x), Double(pt.y), domDX, domDY, domDX, domDY
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Dispatches a direct 1:1 Shadow-DOM-aware scroll delta (used by middle-mouse / Huion drag & momentum).
    static func dispatchDirectScroll(to webView: WKWebView, windowPoint: NSPoint, domDX: Double, domDY: Double) {
        let pt = cssViewportPoint(in: webView, windowPoint: windowPoint)
        let js = String(
            format: "if (window.__adDirectScroll) { window.__adDirectScroll(%.2f, %.2f, %.2f, %.2f); } else { window.scrollBy(%.2f, %.2f); }",
            Double(pt.x), Double(pt.y), domDX, domDY, domDX, domDY
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Immediately cancels any active smooth-scroll animation inside `webView`.
    static func cancelSmoothScroll(in webView: WKWebView) {
        webView.evaluateJavaScript("window.__adCancelSmoothScroll && window.__adCancelSmoothScroll();", completionHandler: nil)
    }

    /// Computes crisp, bounded DOM pixel deltas for a discrete mouse-wheel `NSEvent`.
    /// macOS already applies non-linear acceleration to `scrollingDeltaY` on discrete wheels,
    /// so we compress multi-line bursts and cap every single event to prevent runaway slams to the bottom.
    static func discreteWheelDOMDeltas(from event: NSEvent) -> (dx: Double, dy: Double) {
        var rawX = Double(event.scrollingDeltaX)
        var rawY = Double(event.scrollingDeltaY)
        if event.modifierFlags.contains(.shift) && abs(rawX) < 0.001 && abs(rawY) > 0.001 {
            rawX = rawY
            rawY = 0
        }
        // AppKit scrollingDeltaY < 0 means scroll DOWN -> DOM +dy.
        func scaleAxis(_ raw: Double) -> Double {
            guard abs(raw) > 0.0001 else { return 0 }
            let a = abs(raw)
            let px: Double
            if a < 0.4 {
                px = max(a * 40.0, 24.0)
            } else if a <= 1.0 {
                px = a * 34.0
            } else {
                px = min(180.0, 34.0 * pow(a, 0.72))
            }
            return raw > 0 ? -px : px
        }
        return (scaleAxis(rawX), scaleAxis(rawY))
    }
}
