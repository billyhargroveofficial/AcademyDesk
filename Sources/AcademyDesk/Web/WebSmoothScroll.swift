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

      const MAX_REM = 1800;
      const DAMPING = 14.5; // Reaches ~90% in ~160ms, snappy first frame + silky tail on 60/120Hz
      const STOP_EPS = 0.35;

      let activeTarget = null;
      let remX = 0;
      let remY = 0;
      let fracX = 0;
      let fracY = 0;
      let rafId = 0;
      let fallbackTimerId = 0;
      let lastTs = 0;
      let lastClientX = 0;
      let lastClientY = 0;

      function isReducedMotion() {
        return !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
      }

      function isDocScrollEl(el) {
        return !el || el === document.documentElement || el === document.body || el === window;
      }

      function getScrollMetrics(el) {
        if (isDocScrollEl(el)) {
          const se = document.scrollingElement || document.documentElement || document.body;
          return {
            isDoc: true,
            node: se,
            scrollLeft: window.scrollX || (se ? se.scrollLeft : 0),
            scrollTop: window.scrollY || (se ? se.scrollTop : 0),
            maxLeft: Math.max(0, (se ? se.scrollWidth : 0) - window.innerWidth),
            maxTop: Math.max(0, (se ? se.scrollHeight : 0) - window.innerHeight)
          };
        }
        return {
          isDoc: false,
          node: el,
          scrollLeft: el.scrollLeft,
          scrollTop: el.scrollTop,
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
          if (m.maxLeft <= 1) return false;
          return delta > 0 ? m.scrollLeft < m.maxLeft - 0.5 : m.scrollLeft > 0.5;
        } else {
          if (m.maxTop <= 1) return false;
          return delta > 0 ? m.scrollTop < m.maxTop - 0.5 : m.scrollTop > 0.5;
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
          if (canScrollAxis(cur, dominantAxis, dominantDelta)) {
            return cur;
          }
          cur = nextComposedParent(cur);
          guard++;
        }
        // Fallback: if hovered element is inside a Shadow DOM / inner container that scrolls on the secondary axis
        cur = deepElementFromPoint(x, y);
        guard = 0;
        const otherAxis = dominantAxis === 'x' ? 'y' : 'x';
        const otherDelta = otherAxis === 'x' ? dx : dy;
        if (Math.abs(otherDelta) > 0.5) {
          while (cur && !isDocScrollEl(cur) && guard < 40) {
            if (canScrollAxis(cur, otherAxis, otherDelta)) {
              return cur;
            }
            cur = nextComposedParent(cur);
            guard++;
          }
        }
        return window;
      }

      function applyScrollDelta(el, sx, sy) {
        if (!sx && !sy) return { movedX: false, movedY: false };
        const m = getScrollMetrics(el);
        const beforeX = m.scrollLeft;
        const beforeY = m.scrollTop;
        const nextX = Math.max(0, Math.min(m.maxLeft, beforeX + sx));
        const nextY = Math.max(0, Math.min(m.maxTop, beforeY + sy));
        if (m.isDoc) {
          window.scrollTo({ left: nextX, top: nextY, behavior: 'instant' });
        } else {
          if (typeof el.scrollTo === 'function') {
            el.scrollTo({ left: nextX, top: nextY, behavior: 'instant' });
          } else {
            el.scrollLeft = nextX;
            el.scrollTop = nextY;
          }
        }
        const after = getScrollMetrics(el);
        const hitEdgeX = sx > 0 ? after.scrollLeft >= after.maxLeft - 0.5 : (sx < 0 ? after.scrollLeft <= 0.5 : false);
        const hitEdgeY = sy > 0 ? after.scrollTop >= after.maxTop - 0.5 : (sy < 0 ? after.scrollTop <= 0.5 : false);
        return {
          movedX: Math.abs(after.scrollLeft - beforeX) > 0.01 || (!hitEdgeX && Math.abs(sx) < 1),
          movedY: Math.abs(after.scrollTop - beforeY) > 0.01 || (!hitEdgeY && Math.abs(sy) < 1),
          hitEdgeX,
          hitEdgeY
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

        const dt = lastTs ? Math.min(0.16, Math.max(0.001, (ts - lastTs) / 1000)) : (1 / 120);
        lastTs = ts;

        const factor = 1 - Math.exp(-dt * DAMPING);
        let stepX = Math.abs(remX) <= STOP_EPS ? remX : remX * factor;
        let stepY = Math.abs(remY) <= STOP_EPS ? remY : remY * factor;

        remX -= stepX;
        remY -= stepY;

        fracX += stepX;
        fracY += stepY;

        // Quantize to device-pixel increments (0.5 CSS px on Retina, 1.0 on 1x) while keeping sub-pixel remainder
        const dpr = Math.max(1, Math.min(2, Math.round(window.devicePixelRatio || 1)));
        const applyX = Math.abs(remX) <= STOP_EPS ? fracX : Math.trunc(fracX * dpr) / dpr;
        const applyY = Math.abs(remY) <= STOP_EPS ? fracY : Math.trunc(fracY * dpr) / dpr;
        fracX -= applyX;
        fracY -= applyY;

        let res = applyScrollDelta(activeTarget, applyX, applyY);

        // Scroll chaining: if inner container hit its boundary, seamlessly pass remaining glide to parent!
        if ((Math.abs(applyY) > 0.25 && res.hitEdgeY && !res.movedY) ||
            (Math.abs(applyX) > 0.25 && res.hitEdgeX && !res.movedX)) {
          const next = findScrollableTarget(lastClientX, lastClientY, remX + applyX, remY + applyY);
          if (next && next !== activeTarget) {
            activeTarget = next;
            res = applyScrollDelta(activeTarget, res.movedX ? 0 : applyX, res.movedY ? 0 : applyY);
          } else {
            if (res.hitEdgeX && !res.movedX) { remX = 0; fracX = 0; }
            if (res.hitEdgeY && !res.movedY) { remY = 0; fracY = 0; }
          }
        }

        if (Math.hypot(remX, remY) > STOP_EPS) {
          scheduleNextFrame();
        } else {
          cancelSmooth();
        }
      }

      window.__adSmoothWheel = function(clientX, clientY, dx, dy) {
        if (!Number.isFinite(dx) || !Number.isFinite(dy)) return;
        lastClientX = clientX;
        lastClientY = clientY;

        const target = findScrollableTarget(clientX, clientY, dx, dy);

        if (isReducedMotion()) {
          cancelSmooth();
          applyScrollDelta(target, dx, dy);
          return;
        }

        // Switching scroll containers or reversing direction resets opposing residual glide immediately
        if (activeTarget !== target) {
          remX = 0;
          remY = 0;
          fracX = 0;
          fracY = 0;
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
    static func dispatchSmoothWheel(to webView: WKWebView, windowPoint: NSPoint, domDX: Double, domDY: Double) {
        let pt = cssViewportPoint(in: webView, windowPoint: windowPoint)
        let js = String(
            format: "window.__adSmoothWheel && window.__adSmoothWheel(%.2f, %.2f, %.2f, %.2f);",
            Double(pt.x), Double(pt.y), domDX, domDY
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Dispatches a direct 1:1 Shadow-DOM-aware scroll delta (used by middle-mouse / Huion drag & momentum).
    static func dispatchDirectScroll(to webView: WKWebView, windowPoint: NSPoint, domDX: Double, domDY: Double) {
        let pt = cssViewportPoint(in: webView, windowPoint: windowPoint)
        let js = String(
            format: "window.__adDirectScroll && window.__adDirectScroll(%.2f, %.2f, %.2f, %.2f);",
            Double(pt.x), Double(pt.y), domDX, domDY
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Immediately cancels any active smooth-scroll animation inside `webView`.
    static func cancelSmoothScroll(in webView: WKWebView) {
        webView.evaluateJavaScript("window.__adCancelSmoothScroll && window.__adCancelSmoothScroll();", completionHandler: nil)
    }

    /// Computes crisp DOM pixel deltas for a discrete mouse-wheel `NSEvent`.
    static func discreteWheelDOMDeltas(from event: NSEvent) -> (dx: Double, dy: Double) {
        var rawX = Double(event.scrollingDeltaX)
        var rawY = Double(event.scrollingDeltaY)
        if event.modifierFlags.contains(.shift) && abs(rawX) < 0.001 && abs(rawY) > 0.001 {
            rawX = rawY
            rawY = 0
        }
        // AppKit scrollingDeltaY < 0 means scroll DOWN -> DOM +dy.
        // Scale discrete line ticks (~1-3 per notch) to ~40 px/line, with a floor for ultra-small driver ticks.
        func scaleAxis(_ raw: Double) -> Double {
            guard abs(raw) > 0.0001 else { return 0 }
            let mag = abs(raw) * 42.0
            let boosted = (abs(raw) < 0.45) ? max(mag, 30.0) : mag
            return raw > 0 ? -boosted : boosted
        }
        return (scaleAxis(rawX), scaleAxis(rawY))
    }
}
