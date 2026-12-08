import AcademyDeskCore
import AppKit
import WebKit

/// Multi-tab container for MathAcademy lessons + native Huion lower-button / middle-mouse smooth scrolling
/// with trackpad-like momentum routed by hit-test to ANY visible MathAcademy WebView (left OR right-pinned!).
@MainActor
final class AcademyTabsViewController: NSViewController {
    private let settings: AppSettings
    private let cache: TranslationCache
    private let huion = HuionHIDMonitor.shared
    private var huionListenerID: UUID?

    private(set) var tabs: [AcademyWebViewController] = []
    private(set) var selectedIndex: Int = 0
    private var tabConstraintsByID: [UUID: [NSLayoutConstraint]] = [:]
    private weak var previousSelectedTab: AcademyWebViewController?

    private var tabStripContainer: NSView!
    private var tabScrollView: NSScrollView!
    private var tabStack: NSStackView!
    private var addTabButton: NSButton!
    private var contentContainer: NSView!

    // Native smooth pen/middle-mouse scroll state bound to ONE hit-tested WKWebView per gesture
    private var scrollEventMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private weak var scrollingWebView: WKWebView?
    private var pendingMiddleDownPt: CGPoint?
    private weak var pendingMiddleWebView: WKWebView?
    private var isDraggingWebScroll: Bool = false
    private var isHuionWebDrag: Bool = false
    private var lastScrollWinPt: CGPoint?
    private var dragSamples: [(t: TimeInterval, x: Double, y: Double)] = []
    private var momentumTimer: Timer?
    private var momentumVX: Double = 0
    private var momentumVY: Double = 0
    private var momentumStartTime: TimeInterval = 0
    private var lastDiscreteWheelTime: TimeInterval = 0

    var onOpenSettingsRequested: (() -> Void)?
    var onActiveTabStateChanged: (() -> Void)?
    var onStudyProgressUpdated: ((StudyProgressSnapshot) -> Void)?
    var onPinTabToRightRequested: ((AcademyWebViewController) -> Void)?
    /// Returns true if a tab is currently pinned on the right side (allows swapping even when left has 1 tab).
    var hasRightPinnedTab: () -> Bool = { false }

    var activeTab: AcademyWebViewController? {
        guard selectedIndex >= 0, selectedIndex < tabs.count else { return nil }
        return tabs[selectedIndex]
    }

    init(settings: AppSettings, cache: TranslationCache) {
        self.settings = settings
        self.cache = cache
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        if let m = scrollEventMonitor { NSEvent.removeMonitor(m) }
        if let obs = resignActiveObserver { NotificationCenter.default.removeObserver(obs) }
        if let id = huionListenerID { huion.removeListener(id) }
        momentumTimer?.invalidate()
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 540, height: 600))
        root.wantsLayer = true
        self.view = root

        buildTabStrip(in: root)
        buildContentContainer(in: root)
        installNativeWebPenScroll()

        openNewTab(url: URL(string: "https://mathacademy.com/learn")!, select: true)
        applyDarkMode(settings.isDarkMode)
    }

    // MARK: - Clean 34pt Tab Strip

    private func buildTabStrip(in root: NSView) {
        tabStripContainer = NSView()
        tabStripContainer.translatesAutoresizingMaskIntoConstraints = false
        tabStripContainer.wantsLayer = true

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        tabScrollView = scrollView

        tabStack = NSStackView()
        tabStack.orientation = .horizontal
        tabStack.alignment = .centerY
        tabStack.spacing = 4
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tabStack

        addTabButton = NSButton()
        addTabButton.isBordered = false
        let plusCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        addTabButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Новая вкладка (⌘T)")?.withSymbolConfiguration(plusCfg)
        addTabButton.contentTintColor = .secondaryLabelColor
        addTabButton.toolTip = "Новая вкладка MathAcademy (⌘T)"
        addTabButton.target = self
        addTabButton.action = #selector(addTabClicked)
        addTabButton.translatesAutoresizingMaskIntoConstraints = false

        tabStripContainer.addSubview(scrollView)
        tabStripContainer.addSubview(addTabButton)
        root.addSubview(tabStripContainer)

        NSLayoutConstraint.activate([
            tabStripContainer.topAnchor.constraint(equalTo: root.topAnchor),
            tabStripContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabStripContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabStripContainer.heightAnchor.constraint(equalToConstant: 34),

            scrollView.leadingAnchor.constraint(equalTo: tabStripContainer.leadingAnchor, constant: 10),
            scrollView.trailingAnchor.constraint(equalTo: addTabButton.leadingAnchor, constant: -6),
            scrollView.topAnchor.constraint(equalTo: tabStripContainer.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: tabStripContainer.bottomAnchor),

            tabStack.heightAnchor.constraint(equalTo: scrollView.heightAnchor),

            addTabButton.trailingAnchor.constraint(equalTo: tabStripContainer.trailingAnchor, constant: -8),
            addTabButton.centerYAnchor.constraint(equalTo: tabStripContainer.centerYAnchor),
            addTabButton.widthAnchor.constraint(equalToConstant: 26),
            addTabButton.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func buildContentContainer(in root: NSView) {
        contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(contentContainer)

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: tabStripContainer.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    // MARK: - Single-Owner Native Middle-Button & Huion Touch Scrolling Across Left + Right WebViews!

    private func installNativeWebPenScroll() {
        huionListenerID = huion.addListener { [weak self] snap in
            guard let self else { return }
            if snap.lowerButton && snap.tipContact {
                if !self.isDraggingWebScroll,
                   let win = self.view.window {
                    let winPt = win.convertPoint(fromScreen: NSEvent.mouseLocation)
                    if let targetWV = self.topmostWebView(atWindowPoint: winPt) {
                        self.beginWebDragScroll(on: targetWV, atWindowPoint: winPt, isHuion: true)
                    }
                }
            } else if self.isDraggingWebScroll && self.isHuionWebDrag {
                self.endWebDragScroll(allowMomentum: true)
            }
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cancelAllWebDragAndMomentum()
            }
        }

        scrollEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [
            .scrollWheel, .otherMouseDown, .otherMouseDragged, .otherMouseUp, .mouseMoved
        ]) { [weak self] event in
            guard let self, let eventWin = event.window else { return event }
            if event.type == .scrollWheel {
                return self.handleSmoothWheelEvent(event, in: eventWin)
            }
            guard let mainWin = self.view.window, eventWin === mainWin else { return event }
            return self.handleWebScrollEvent(event)
        }
    }

    /// Hit-tests `window.contentView` to find the exact unoccluded `WKWebView` under `winPt`.
    /// Works across left MathAcademy tabs, right pinned reference tab, right AI (ChatGPT/Gemini), and popup windows.
    /// Returns nil when over canvas, SnipOverlay, resize handles, buttons, or Calculator!
    private func topmostWebView(in window: NSWindow?, atWindowPoint winPt: NSPoint) -> WKWebView? {
        guard let win = window, let content = win.contentView else { return nil }
        let ptInSuper = content.superview?.convert(winPt, from: nil) ?? winPt
        guard let hit = content.hitTest(ptInSuper) else { return nil }
        var cursor: NSView? = hit
        while let v = cursor {
            if v is SnipOverlayView || v is NSControl || v is InfiniteCanvasView {
                return nil
            }
            if let wv = v as? WKWebView {
                return wv
            }
            cursor = v.superview
        }
        return nil
    }

    private func topmostWebView(atWindowPoint winPt: NSPoint) -> WKWebView? {
        topmostWebView(in: view.window, atWindowPoint: winPt)
    }

    /// Intercepts discrete mouse-wheel ticks over ANY `WKWebView` and feeds them into the
    /// 120Hz/display-synced `WebSmoothScroll` engine; leaves trackpad/Magic Mouse & Cmd-zoom 100% native!
    private func handleSmoothWheelEvent(_ event: NSEvent, in eventWin: NSWindow) -> NSEvent? {
        let winPt = event.locationInWindow
        guard let targetWV = topmostWebView(in: eventWin, atWindowPoint: winPt) else {
            return event
        }
        if targetWV.url?.pathExtension.lowercased() == "pdf" {
            return event
        }
        // Preserve native browser zoom on Cmd/Ctrl + Wheel
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) {
            return event
        }
        // Any scrollWheel input immediately yields Huion/middle-mouse momentum so two scroll engines NEVER fight!
        if momentumTimer != nil {
            stopMomentum()
        }
        // Trackpad / Magic Mouse / pixel-smooth driver: keep native macOS rubber-band & ProMotion momentum!
        if event.hasPreciseScrollingDeltas {
            let now = ProcessInfo.processInfo.systemUptime
            if event.phase == .began || (now - lastDiscreteWheelTime) < 1.0 {
                lastDiscreteWheelTime = 0
                WebSmoothScroll.cancelSmoothScroll(in: targetWV)
            }
            return event
        }
        // Respect Reduce Motion accessibility setting
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            return event
        }
        guard event.phase.isEmpty && event.momentumPhase.isEmpty else {
            return event
        }
        let (domDX, domDY) = WebSmoothScroll.discreteWheelDOMDeltas(from: event)
        guard abs(domDX) > 0.01 || abs(domDY) > 0.01 else {
            return event
        }
        lastDiscreteWheelTime = ProcessInfo.processInfo.systemUptime
        WebSmoothScroll.dispatchSmoothWheel(to: targetWV, windowPoint: winPt, domDX: domDX, domDY: domDY)
        return nil
    }

    private func handleWebScrollEvent(_ event: NSEvent) -> NSEvent? {
        let winPt = event.locationInWindow

        if event.type == .mouseMoved {
            if isDraggingWebScroll && huion.snapshot.lowerButton && huion.snapshot.tipContact {
                continueWebDragScroll(toWindowPoint: winPt)
            }
            return event
        }

        guard event.buttonNumber == 2 else { return event }

        switch event.type {
        case .otherMouseDown:
            guard let targetWV = topmostWebView(atWindowPoint: winPt) else { return event }
            // Huion stylus hovering in air -> never scroll
            if huion.snapshot.hasValidReport && huion.snapshot.inRange && !huion.snapshot.tipContact {
                return nil
            }
            if huion.snapshot.hasValidReport && huion.snapshot.inRange && huion.snapshot.tipContact {
                beginWebDragScroll(on: targetWV, atWindowPoint: winPt, isHuion: true)
                return nil
            }
            // Regular mouse middle-down: wait for >4pt movement so plain middle-click on links opens in a new tab!
            pendingMiddleDownPt = winPt
            pendingMiddleWebView = targetWV
            stopMomentum()
            return event

        case .otherMouseDragged:
            if huion.snapshot.hasValidReport && huion.snapshot.inRange {
                if !huion.snapshot.tipContact {
                    if isDraggingWebScroll { endWebDragScroll(allowMomentum: true) }
                    return topmostWebView(atWindowPoint: winPt) != nil ? nil : event
                }
                if isDraggingWebScroll {
                    continueWebDragScroll(toWindowPoint: winPt)
                    return nil
                }
                if let targetWV = topmostWebView(atWindowPoint: winPt) {
                    beginWebDragScroll(on: targetWV, atWindowPoint: winPt, isHuion: true)
                    return nil
                }
                return event
            }
            if isDraggingWebScroll {
                continueWebDragScroll(toWindowPoint: winPt)
                return nil
            }
            if let start = pendingMiddleDownPt, let targetWV = pendingMiddleWebView {
                if hypot(winPt.x - start.x, winPt.y - start.y) > 4.0 {
                    beginWebDragScroll(on: targetWV, atWindowPoint: start, isHuion: false)
                    continueWebDragScroll(toWindowPoint: winPt)
                    pendingMiddleDownPt = nil
                    pendingMiddleWebView = nil
                    return nil
                }
            }
            return event

        case .otherMouseUp:
            pendingMiddleDownPt = nil
            pendingMiddleWebView = nil
            if isDraggingWebScroll {
                endWebDragScroll(allowMomentum: true)
                return nil
            }
            return event

        default:
            return event
        }
    }

    private func cancelAllWebDragAndMomentum() {
        pendingMiddleDownPt = nil
        pendingMiddleWebView = nil
        isDraggingWebScroll = false
        isHuionWebDrag = false
        lastScrollWinPt = nil
        dragSamples.removeAll()
        stopMomentum()
    }

    private func beginWebDragScroll(on webView: WKWebView, atWindowPoint winPt: CGPoint, isHuion: Bool) {
        stopMomentum()
        scrollingWebView = webView
        isDraggingWebScroll = true
        isHuionWebDrag = isHuion
        lastScrollWinPt = winPt
        dragSamples = [(ProcessInfo.processInfo.systemUptime, Double(winPt.x), Double(winPt.y))]
    }

    private func continueWebDragScroll(toWindowPoint winPt: CGPoint) {
        // Safety watchdogs: never allow a missed mouseUp outside window or dropped HID release to lock scroll!
        if isHuionWebDrag {
            guard huion.snapshot.lowerButton && huion.snapshot.tipContact else {
                endWebDragScroll(allowMomentum: false)
                return
            }
        } else {
            guard (NSEvent.pressedMouseButtons & (1 << 2)) != 0 else {
                endWebDragScroll(allowMomentum: false)
                return
            }
        }
        guard let prev = lastScrollWinPt, let wv = scrollingWebView else {
            lastScrollWinPt = winPt
            return
        }
        let dx = Double(winPt.x - prev.x)
        let dy = Double(winPt.y - prev.y)
        lastScrollWinPt = winPt

        // AppKit window Y increases UP; dragging finger/pen UP (+dy) scrolls page DOWN (+scrollY)!
        scrollWebView(wv, dx: -dx, dy: dy)

        let now = ProcessInfo.processInfo.systemUptime
        dragSamples.append((now, Double(winPt.x), Double(winPt.y)))
        if dragSamples.count > 8 {
            dragSamples.removeFirst(dragSamples.count - 8)
        }
    }

    private func endWebDragScroll(allowMomentum: Bool) {
        isDraggingWebScroll = false
        isHuionWebDrag = false
        lastScrollWinPt = nil
        momentumTimer?.invalidate()
        momentumTimer = nil
        guard allowMomentum,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              scrollingWebView != nil else {
            scrollingWebView = nil
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let recent = dragSamples.filter { now - $0.t <= 0.085 }
        guard let first = recent.first, let last = recent.last, (last.t - first.t) >= 0.01 else {
            scrollingWebView = nil
            return
        }
        let dt = last.t - first.t
        let rawVX = -(last.x - first.x) / dt
        let rawVY = (last.y - first.y) / dt
        guard hypot(rawVX, rawVY) >= 260 else {
            scrollingWebView = nil
            return
        }

        let maxVelocity = 2200.0
        momentumVX = max(-maxVelocity, min(maxVelocity, rawVX))
        momentumVY = max(-maxVelocity, min(maxVelocity, rawVY))
        momentumStartTime = now
        momentumTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepMomentum()
            }
        }
    }

    private func stepMomentum() {
        let elapsed = ProcessInfo.processInfo.systemUptime - momentumStartTime
        guard !isDraggingWebScroll,
              elapsed <= 1.2,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let wv = scrollingWebView, !wv.isHiddenOrHasHiddenAncestor, wv.window != nil else {
            stopMomentum()
            return
        }
        momentumVX *= 0.92
        momentumVY *= 0.92
        if hypot(momentumVX, momentumVY) < 28 {
            stopMomentum()
            return
        }
        scrollWebView(wv, dx: momentumVX / 60.0, dy: momentumVY / 60.0)
    }

    func stopMomentum() {
        momentumTimer?.invalidate()
        momentumTimer = nil
        momentumVX = 0
        momentumVY = 0
        if !isDraggingWebScroll {
            scrollingWebView = nil
        }
    }

    private func scrollWebView(_ wv: WKWebView, dx: Double, dy: Double) {
        // Use Shadow-DOM-aware scroll routing so middle-mouse & Huion pen drag works across
        // MathAcademy, wide MathJax formulas, AND ChatGPT/Gemini inner chat scroll containers!
        let winPt = lastScrollWinPt ?? {
            if let win = wv.window {
                return win.mouseLocationOutsideOfEventStream
            }
            return NSPoint(x: wv.bounds.midX, y: wv.bounds.midY)
        }()
        WebSmoothScroll.dispatchDirectScroll(to: wv, windowPoint: winPt, domDX: dx, domDY: dy)
    }

    // MARK: - Tab Lifecycle & Zero-Reload Reparenting

    @discardableResult
    func openNewTab(url: URL?, configuration: WKWebViewConfiguration? = nil, select: Bool = true) -> AcademyWebViewController {
        let vc = AcademyWebViewController(
            settings: settings,
            cache: cache,
            initialURL: url,
            sharedConfiguration: configuration
        )
        wireTabCallbacks(vc)
        attachTabView(vc)
        tabs.append(vc)
        if select || tabs.count == 1 {
            selectTab(at: tabs.count - 1)
        } else {
            vc.view.isHidden = true
            rebuildTabBar()
        }
        return vc
    }

    private func wireTabCallbacks(_ vc: AcademyWebViewController) {
        vc.onOpenSettingsRequested = { [weak self] in
            self?.onOpenSettingsRequested?()
        }
        vc.onTitleOrNavChanged = { [weak self] in
            self?.rebuildTabBar()
            self?.syncActiveTabMetadata()
        }
        vc.onStudyProgressUpdated = { [weak self] snap in
            self?.onStudyProgressUpdated?(snap)
        }
        vc.onRequestNewTab = { [weak self] targetURL, cfg in
            self?.openNewTab(url: targetURL, configuration: cfg, select: true)
        }
        vc.onRequestCloseTab = { [weak self] closing in
            guard let self, let idx = self.tabs.firstIndex(where: { $0.tabID == closing.tabID }) else { return }
            self.closeTab(at: idx)
        }
    }

    private func attachTabView(_ vc: AcademyWebViewController) {
        addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(vc.view)
        let cs = [
            vc.view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            vc.view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            vc.view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        ]
        NSLayoutConstraint.activate(cs)
        tabConstraintsByID[vc.tabID] = cs
    }

    /// Detaches a live tab from the left strip WITHOUT stopping or reloading its WKWebView (for pinning to right island!).
    func detachTabForPin(_ tab: AcademyWebViewController, allowEmptyLeft: Bool = false) -> Int? {
        guard let idx = tabs.firstIndex(where: { $0.tabID == tab.tabID }) else { return nil }
        // Only allow detaching the last left tab if we're swapping with an existing right-pinned tab
        guard tabs.count > 1 || allowEmptyLeft || hasRightPinnedTab() else { return nil }

        let wasSelected = (idx == selectedIndex)
        let prevSelected = activeTab

        if scrollingWebView === tab.webView {
            isDraggingWebScroll = false
            stopMomentum()
        }

        if let cs = tabConstraintsByID.removeValue(forKey: tab.tabID) {
            NSLayoutConstraint.deactivate(cs)
        }
        tab.view.removeFromSuperview()
        tab.removeFromParent()
        tabs.remove(at: idx)

        if !tabs.isEmpty {
            if wasSelected {
                if let prev = previousSelectedTab, let prevIdx = tabs.firstIndex(where: { $0.tabID == prev.tabID }) {
                    selectTab(at: prevIdx)
                } else {
                    selectTab(at: max(0, min(idx - 1, tabs.count - 1)))
                }
            } else if let prevSelected, let keepIdx = tabs.firstIndex(where: { $0.tabID == prevSelected.tabID }) {
                selectedIndex = keepIdx
                rebuildTabBar()
                syncActiveTabMetadata()
            }
        } else {
            rebuildTabBar()
            syncActiveTabMetadata()
        }
        return idx
    }

    /// Reinserts a live right-pinned tab back into the left strip WITHOUT reloading its WKWebView!
    func reinsertPinnedTab(_ tab: AcademyWebViewController, at preferredIndex: Int, select: Bool) {
        let currentSelected = activeTab
        wireTabCallbacks(tab)
        attachTabView(tab)

        let clampedIdx = max(0, min(preferredIndex, tabs.count))
        tabs.insert(tab, at: clampedIdx)

        if select || tabs.count == 1 {
            selectTab(at: clampedIdx)
        } else {
            tab.view.isHidden = true
            if let currentSelected, let keepIdx = tabs.firstIndex(where: { $0.tabID == currentSelected.tabID }) {
                selectedIndex = keepIdx
            }
            rebuildTabBar()
            syncActiveTabMetadata()
        }
    }

    func selectTab(at index: Int) {
        guard index >= 0, index < tabs.count else { return }
        if selectedIndex >= 0, selectedIndex < tabs.count, selectedIndex != index {
            previousSelectedTab = tabs[selectedIndex]
        }
        stopMomentum()
        selectedIndex = index
        for (i, tab) in tabs.enumerated() {
            tab.view.isHidden = (i != selectedIndex)
        }
        rebuildTabBar()
        scrollSelectedTabIntoView()
        syncActiveTabMetadata()
    }

    func selectNextTab() {
        guard tabs.count > 1 else { return }
        selectTab(at: (selectedIndex + 1) % tabs.count)
    }

    func selectPreviousTab() {
        guard tabs.count > 1 else { return }
        selectTab(at: (selectedIndex - 1 + tabs.count) % tabs.count)
    }

    func closeTab(at index: Int) {
        guard index >= 0, index < tabs.count else { return }
        if tabs.count == 1 {
            tabs[0].goHome()
            return
        }
        let currentSelected = activeTab
        let removed = tabs.remove(at: index)
        if scrollingWebView === removed.webView {
            isDraggingWebScroll = false
            stopMomentum()
        }
        removed.detachAndStop()
        if let cs = tabConstraintsByID.removeValue(forKey: removed.tabID) {
            NSLayoutConstraint.deactivate(cs)
        }
        removed.view.removeFromSuperview()
        removed.removeFromParent()

        // Preserve selected tab by identity if a background tab was closed!
        if let currentSelected, currentSelected.tabID != removed.tabID,
           let keepIdx = tabs.firstIndex(where: { $0.tabID == currentSelected.tabID }) {
            selectTab(at: keepIdx)
        } else {
            selectTab(at: min(index, tabs.count - 1))
        }
    }

    func closeActiveTab() {
        closeTab(at: selectedIndex)
    }

    @objc private func addTabClicked() {
        openNewTab(url: URL(string: "https://mathacademy.com/learn")!, select: true)
    }

    @objc private func tabButtonClicked(_ sender: NSButton) {
        selectTab(at: sender.tag)
    }

    @objc private func pinTabButtonClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0, idx < tabs.count else { return }
        onPinTabToRightRequested?(tabs[idx])
    }

    @objc private func closeTabButtonClicked(_ sender: NSButton) {
        closeTab(at: sender.tag)
    }

    private func scrollSelectedTabIntoView() {
        guard selectedIndex >= 0, selectedIndex < tabStack.arrangedSubviews.count else { return }
        let pill = tabStack.arrangedSubviews[selectedIndex]
        tabStack.layoutSubtreeIfNeeded()
        pill.scrollToVisible(pill.bounds.insetBy(dx: -8, dy: 0))
    }

    func rebuildTabBar() {
        for v in tabStack.arrangedSubviews {
            tabStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let isDark = settings.isDarkMode
        let canPinRight = (tabs.count > 1 || hasRightPinnedTab())

        for (i, tab) in tabs.enumerated() {
            let isSelected = (i == selectedIndex)
            let pill = NSView()
            pill.wantsLayer = true
            pill.layer?.cornerRadius = 13
            pill.layer?.cornerCurve = .continuous
            pill.layer?.backgroundColor = isSelected
                ? (isDark ? NSColor.white.withAlphaComponent(0.11).cgColor : NSColor.black.withAlphaComponent(0.075).cgColor)
                : NSColor.clear.cgColor
            pill.translatesAutoresizingMaskIntoConstraints = false

            let titleBtn = NSButton(title: tab.tabDisplayTitle, target: self, action: #selector(tabButtonClicked(_:)))
            titleBtn.tag = i
            titleBtn.isBordered = false
            titleBtn.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
            titleBtn.contentTintColor = isSelected ? .labelColor : .secondaryLabelColor
            titleBtn.lineBreakMode = .byTruncatingTail
            titleBtn.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(titleBtn)

            var trailingAnchorView: NSView = titleBtn
            var rightEdgeConstraints: [NSLayoutConstraint] = [
                pill.heightAnchor.constraint(equalToConstant: 26),
                titleBtn.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
                titleBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                titleBtn.widthAnchor.constraint(lessThanOrEqualToConstant: canPinRight ? 132 : 210)
            ]

            if canPinRight {
                let pinBtn = NSButton()
                pinBtn.tag = i
                pinBtn.isBordered = false
                let pinCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
                pinBtn.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Закрепить справа")?.withSymbolConfiguration(pinCfg)
                pinBtn.contentTintColor = .secondaryLabelColor
                pinBtn.toolTip = "Закрепить вкладку справа (⌃⌘P)"
                pinBtn.target = self
                pinBtn.action = #selector(pinTabButtonClicked(_:))
                pinBtn.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(pinBtn)

                rightEdgeConstraints.append(contentsOf: [
                    pinBtn.leadingAnchor.constraint(equalTo: trailingAnchorView.trailingAnchor, constant: 4),
                    pinBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                    pinBtn.widthAnchor.constraint(equalToConstant: 20),
                    pinBtn.heightAnchor.constraint(equalToConstant: 20)
                ])
                trailingAnchorView = pinBtn
            }

            if tabs.count > 1 {
                let closeBtn = NSButton()
                closeBtn.tag = i
                closeBtn.isBordered = false
                let cfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
                closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Закрыть вкладку")?.withSymbolConfiguration(cfg)
                closeBtn.toolTip = "Закрыть вкладку «\(tab.tabDisplayTitle)»"
                closeBtn.contentTintColor = .secondaryLabelColor
                closeBtn.target = self
                closeBtn.action = #selector(closeTabButtonClicked(_:))
                closeBtn.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(closeBtn)

                rightEdgeConstraints.append(contentsOf: [
                    closeBtn.leadingAnchor.constraint(equalTo: trailingAnchorView.trailingAnchor, constant: 1),
                    closeBtn.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -4),
                    closeBtn.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                    closeBtn.widthAnchor.constraint(equalToConstant: 20),
                    closeBtn.heightAnchor.constraint(equalToConstant: 20)
                ])
            } else {
                rightEdgeConstraints.append(
                    trailingAnchorView.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: canPinRight ? -6 : -10)
                )
            }

            NSLayoutConstraint.activate(rightEdgeConstraints)
            tabStack.addArrangedSubview(pill)
        }
    }

    func syncActiveTabMetadata() {
        if let active = activeTab {
            settings.currentLessonTitle = active.tabDisplayTitle
            settings.translationInFlight = active.tabTranslationInFlight
            settings.translationError = active.tabTranslationError
        }
        onActiveTabStateChanged?()
    }

    // MARK: - Broadcast Controls Across Left Tabs

    func applyDarkChrome(_ dark: Bool) {
        let stripBg = dark
            ? NSColor(srgbRed: 26.0 / 255.0, green: 26.0 / 255.0, blue: 26.0 / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.968, alpha: 1.0)
        tabStripContainer?.layer?.backgroundColor = stripBg.cgColor
        rebuildTabBar()
    }

    func applyDarkMode(_ dark: Bool) {
        applyDarkChrome(dark)
        for tab in tabs {
            tab.applyDarkMode(dark)
        }
    }

    func applyTranslationEnabled(_ enabled: Bool) {
        for tab in tabs { tab.applyTranslationEnabled(enabled) }
    }

    func retryTranslation() {
        for tab in tabs { tab.retryTranslation() }
    }

    func clearMemoryCacheAndRetranslate() {
        for tab in tabs { tab.clearMemoryCacheAndRetranslate() }
    }

    func applyZoom(_ zoom: Double) {
        for tab in tabs { tab.setZoom(zoom) }
    }

    func goBack() { activeTab?.goBack() }
    func goForward() { activeTab?.goForward() }
    func reloadActive() { activeTab?.reloadPage() }
    func focusActiveWebView() { activeTab?.focusWebView() }

    var canGoBack: Bool { activeTab?.webView.canGoBack ?? false }
    var canGoForward: Bool { activeTab?.webView.canGoForward ?? false }
    var isAnySnipActive: Bool { tabs.contains(where: \.isSnipActive) }

    func beginSnip(completion: @escaping @MainActor (CGImage, CGSize) -> Void) {
        activeTab?.beginSnip(completion: completion)
    }
}
