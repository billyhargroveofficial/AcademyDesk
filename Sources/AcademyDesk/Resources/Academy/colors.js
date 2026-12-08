'use strict';
// Цветные формулы и текст (\color{blue}, \color{red}… → style="color: …") на тёмном фоне почти не видны.
// В тёмной теме заменяем такие цвета на светлые с тем же оттенком.
(() => {
  if (window.__matColors) return;
  window.__matColors = true;
  const root = document.documentElement;
  const SEL = '[style*="color"]';
  const touched = new Set();

  const isDark = () => root.classList.contains('mat-dark');

  const probe = document.createElement('span');
  function toRgb(c) {
    probe.style.color = '';
    probe.style.color = c;
    if (!probe.style.color) return null;
    (document.body || root).append(probe);
    const m = getComputedStyle(probe).color.match(/[\d.]+/g);
    probe.remove();
    return m && m.slice(0, 3).map(Number);
  }
  function hsl([r, g, b]) {
    r /= 255; g /= 255; b /= 255;
    const max = Math.max(r, g, b), min = Math.min(r, g, b), l = (max + min) / 2, d = max - min;
    if (!d) return [0, 0, l];
    const s = d / (1 - Math.abs(2 * l - 1));
    const h = max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
    return [(h * 60 + 360) % 360, s, l];
  }
  function bright(orig) {
    const rgb = toRgb(orig);
    if (!rgb) return null;
    let [h, s] = hsl(rgb);
    if (s < 0.2) return null;
    const blue = h > 200 && h < 260;
    if (blue) h = 215;
    return `hsl(${Math.round(h)} ${Math.round(Math.max(s, 0.75) * 100)}% ${blue ? 70 : 66}%)`;
  }

  function fix(el) {
    if (!el.dataset.matColor) {
      const c = el.style.getPropertyValue('color');
      if (!c) return;
      el.dataset.matColor = c;
    }
    const b = bright(el.dataset.matColor);
    if (!b) return;
    el.style.setProperty('color', b, 'important');
    el.classList.add('mat-keep');
    touched.add(el);
  }
  function restore() {
    for (const el of touched) {
      el.style.setProperty('color', el.dataset.matColor);
      el.classList.remove('mat-keep');
    }
    touched.clear();
  }

  let current = false;
  function run() {
    const d = isDark();
    if (d !== current) { restore(); current = d; }
    if (!d) return;
    for (const el of document.querySelectorAll(SEL)) if (!touched.has(el)) fix(el);
  }
  let t = 0;
  const later = () => { clearTimeout(t); t = setTimeout(run, 100); };
  new MutationObserver(later).observe(root, { childList: true, subtree: true, attributes: true, attributeFilter: ['class'] });
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
  else run();
})();
