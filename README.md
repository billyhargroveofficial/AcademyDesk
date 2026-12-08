<div align="center">

# AcademyDesk

**Read Math Academy, sketch proofs on an infinite vector canvas, check exact fractions, pin a topic reference, and ask ChatGPT or Gemini — all inside one native macOS Liquid Glass window.**

![macOS](https://img.shields.io/badge/macOS-15.0%2B%20(Liquid%20Glass%20on%20macOS%2026%2F27)-111111?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![AppKit + SwiftUI](https://img.shields.io/badge/UI-AppKit%20%2B%20SwiftUI%20%2B%20WebKit-0A84FF?style=flat-square)
![License: MIT](https://img.shields.io/badge/License-MIT-30D158?style=flat-square)

<br />

<img src="docs/screenshots/ai-split-dark.png" alt="AcademyDesk — 4-Island Dark Mode with Math Academy, Calculator, Infinite Canvas, Pinned Reference Tab, and ChatGPT/Gemini" width="100%" />

*Illustrative demo workspace showing all four floating Liquid Glass islands simultaneously: Math Academy lesson + Scientific Calculator on the left, infinite vector scratchpad in the center, and a vertically split Topic Reference + ChatGPT/Gemini panel on the right.*

</div>

---

## Why AcademyDesk?

Studying mathematics on [Math Academy](https://mathacademy.com) usually means juggling four windows at once: the lesson page, a review topic tab, a scratchpad app, a calculator, and an AI tutor. **AcademyDesk** unifies them into a single, distraction-free, edge-to-edge macOS canvas with independently resizable floating Liquid Glass islands.

### Key Highlights

- **Edge-to-Edge Infinite Vector Canvas**
  - Smooth double-precision infinite board with zoom-to-cursor (`⌘` + scroll / pinch), 1:1 panning (middle mouse button, `Space`, `F18`, two-finger trackpad, or **Huion Inspiroy 2L** pen lower button + physical tip contact via native IOKit HID).
  - Adaptive **3-pass C² Gaussian mouse stabilization** with tapered endpoints and two-scale sharp corner preservation (`√`, `7`, tiny loops `o`), plus stylus pressure modulation for drawing tablets.
  - **Floating Formula Sheet (`∑` / `⌘⇧F`)** in 3 states: compact pill, translucent feathered-edge **Peek** overlay (read-only pan & zoom while writing on your lesson), and full-pane **Edit** mode with independent Undo/Redo.
  - **Portable `.board` Library (`⌘O`)**: every lesson is a self-contained `.board` bundle stored in a user-chosen folder (`~/Documents/AcademyDesk/` by default), with instant search across hundreds of lessons, Finder integration, and atomic corruption-safe saves.

- **Narrow-Column Math Academy Browser (Zero Horizontal Scroll)**
  - Multi-tab `WKWebView` with persistent session, instant dark/light theme across the entire window, native dark scrollbar, and a live responsive layout engine (`dark.js` + `dark.css`) that keeps `/learn`, `/topics/...`, `/courses/...`, progress bars, right-side icons (`?`, `×`), and question cards comfortably usable down to `260–420 px` wide.
  - **Snip to Canvas (`⌃⌘X`)**: draw a marquee over any equation or graph in Math Academy and drop a Retina snapshot straight onto the active canvas.
  - **Optional Built-In Translation (`RU / EN`)**: preserves MathJax/LaTeX formulas atomically via DeepSeek API with local SQLite caching. *(Enabled by default; requires your own DeepSeek API key stored in macOS Keychain, sends only page text chunks to DeepSeek, and caches results locally.)*

- **Right-Pinned Reference Tab (`⌃⌘P`) + Dockable AI Assistant (`⌃⌘A`)**
  - **Pin any Math Academy tab to the right** (`sidebar.right` button or `⌃⌘P`) — the exact live `WKWebView` moves with **zero reload**, preserving scroll position and state.
  - **Built-in ChatGPT & Gemini Island (`⌃⌘A`)**: switch between live ChatGPT and Gemini sessions with zero reload, native macOS Safari User-Agent + OAuth popup sign-in, persistent cookies, and native file upload (`NSOpenPanel`) for screenshots.
  - **Flexible Right Column**: display only the Pinned Reference Tab, only ChatGPT/Gemini, or **both stacked vertically** with a smooth draggable horizontal split handle and independent left-edge width resizing.

- **Apple-Style Scientific Calculator (`⌃⌘K` / `⌃⌥⌘K`)**
  - Custom Swift exact-rational expression engine displaying both exact fractions and decimals (`5/6 · 0.833333333333`, click to copy without stealing focus), `Rad/Deg`, `2nd` layer, combinatorics (`nCr`, `nPr`), memory (`M`), history, 3 height modes, and **one-click Left ↔ Right docking** (`⌃⌥⌘K`).

---

## Gallery

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/hero-dark.png" alt="Dark Mode with Floating Formula Peek" />
      <p align="center"><sub><b>Dark Mode + Floating Formula Peek</b> — translucent reference sheet hovering over the active lesson board</sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/hero-light.png" alt="Full-Window Light Mode" />
      <p align="center"><sub><b>Full-Window Light Mode</b> — unified Aqua Liquid Glass chrome, light canvas, and synced light islands</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/three-islands-dark.png" alt="Three-Island Mode with Right-Docked Calculator" />
      <p align="center"><sub><b>Right-Docked Calculator + Pinned Reference</b> — snap the calculator left or right with <code>⌃⌥⌘K</code></sub></p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/ai-split-dark.png" alt="Four-Island Mode with Vertical Reference + AI Split" />
      <p align="center"><sub><b>Vertical Right Split (Reference + ChatGPT / Gemini)</b> — drag the handle between them to resize</sub></p>
    </td>
  </tr>
</table>

---

## Quick Start

### Requirements

- **Runtime:** macOS 15.0+ (Apple Silicon; native `NSGlassEffectView` Liquid Glass activates automatically on macOS 26/27 with a clean `NSVisualEffectView` fallback on macOS 15).
- **Build from source:** Xcode / Swift 6 toolchain with the **macOS 27 SDK** (needed at compile time for `NSGlassEffectView.effectIsInteractive` availability checks).

### Build & Run

```bash
git clone https://github.com/billyhargroveofficial/AcademyDesk.git
cd AcademyDesk

# Build, verify codesign, and output build/AcademyDesk.app (without touching /Applications)
./build.sh release --no-install
open build/AcademyDesk.app

# Or build and install directly into /Applications/AcademyDesk.app
./build.sh release
open /Applications/AcademyDesk.app
```

> `build.sh` automatically signs with your local `Apple Development` certificate if present, or falls back to verified ad-hoc signing (`codesign --verify --deep --strict`).

### Running Tests

```bash
# Unit, storage, ink geometry, and AppKit/WebKit E2E tests
swift test
```

- `swift test` runs headless/offscreen AppKit & WebKit integration checks (hit-testing, popover anchoring, tab pinning & swapping, AI vertical split, narrow reflow, ink stabilization, and board persistence).
- Optional GUI automation in [`Scripts/e2e.sh`](Scripts/e2e.sh) drives a live running instance via Hammerspoon (`hs`) and requires **Accessibility** and **Screen Recording** permissions; run it on a scratch board.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌃⌘A` | Toggle right **AI Assistant** island (ChatGPT / Gemini) |
| `⌃⌘P` | Pin active Math Academy tab to the right / return it left (zero reload) |
| `⌃⌘K` | Cycle Calculator mode (Scientific → Compact → Hidden) |
| `⌃⌥⌘K` | Move Calculator between Bottom-Left and Bottom-Right |
| `⌘⇧F` | Toggle Floating **Formula Peek** (or save & exit Formula Edit mode) |
| `⌃⌘X` | **Snip** region from Math Academy onto the active canvas |
| `⌘O` / `⌘N` | Open `.board` Library & search / Create new lesson board |
| `⌘T` / `⌘W` / `⌃Tab` | New tab / Close tab / Next Math Academy tab |
| `⌘⇧D` / `⌥⇧D` | Toggle Dark / Light theme across the whole window |
| `⌘⇧T` / `⌥⇧T` | Toggle DeepSeek `RU / EN` translation |
| `1–4` or `B, E, V, H` | Switch tool: Pen / Eraser / Select / Hand (works in EN & RU layouts) |
| `Middle-click` / `Space` / `F18` | 1:1 canvas panning (or Huion lower button + tip contact) |
| `⌘Z` / `⇧⌘Z` | Undo / Redo (independent stacks for Lesson and Formulas) |
| `⌘,` | Settings (DeepSeek API key in Keychain, cache, `.board` folder) |

---

## Architecture

```text
Sources/
├── AcademyDeskCore/             # Pure Swift 6 domain engine (zero AppKit UI coupling)
│   ├── InkGeometry.swift        # Double-precision camera, C² mouse/stylus smoothing, Catmull-Rom ribbon
│   ├── ExpressionEngine.swift   # Exact rational + scientific calculator parser & evaluator
│   ├── BoardLibraryStore.swift  # Atomic .board package storage, search & legacy migration
│   ├── DeepSeekClient.swift     # LaTeX-safe batch translation client
│   ├── TranslationCache.swift   # Local SQLite translation cache
│   └── KeychainStore.swift      # Native macOS Keychain wrapper
└── AcademyDesk/                 # Native macOS AppKit + SwiftUI Liquid Glass application
    ├── App/                     # Entry point, menus & cold-launch .board routing
    ├── Workspace/               # WorkspaceWindowController & FloatingIslandView
    ├── Canvas/                  # InfiniteCanvasView, FormulaPeekOverlayView & popovers
    ├── Web/                     # MathAcademy tabs, PinnedReferenceTab, AIAssistant (ChatGPT/Gemini) & Snip
    ├── Calculator/              # Apple-style SwiftUI scientific calculator
    ├── Library/                 # .board library popover
    ├── Settings/                # AppSettings & SettingsSheetView
    ├── Shared/                  # GlassChromeFactory, InkColorPalette & HuionHIDMonitor
    └── Resources/Academy/       # dark.js, dark.css, content.js, colors.js, bridge.js
```

---

## License

Released under the [MIT License](LICENSE).
