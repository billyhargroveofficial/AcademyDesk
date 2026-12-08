import AcademyDeskCore
import AppKit
import SwiftUI

/// Compact 14×14 circular progress ring for the top Liquid Glass Daily Progress pill.
@MainActor
private final class ProgressRingBadgeView: NSView {
    private let trackLayer = CAShapeLayer()
    private let arcLayer = CAShapeLayer()

    override var intrinsicContentSize: NSSize { NSSize(width: 14, height: 14) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let center = CGPoint(x: 7, y: 7)
        let path = CGMutablePath()
        // AppKit non-flipped layer: +pi/2 is 12 o'clock, clockwise = true sweeps rightward around the top!
        path.addArc(center: center, radius: 5.5, startAngle: .pi / 2, endAngle: .pi / 2 - .pi * 2, clockwise: true)

        trackLayer.path = path
        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.lineWidth = 2.0
        layer?.addSublayer(trackLayer)

        arcLayer.path = path
        arcLayer.fillColor = NSColor.clear.cgColor
        arcLayer.lineWidth = 2.1
        arcLayer.lineCap = .round
        arcLayer.strokeEnd = 0
        layer?.addSublayer(arcLayer)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 14),
            heightAnchor.constraint(equalToConstant: 14)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(progress: Double, goalReached: Bool, isDark: Bool, animated: Bool) {
        let clamped = CGFloat(max(0.0, min(1.0, progress)))
        trackLayer.strokeColor = (isDark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.14)).cgColor
        arcLayer.strokeColor = (goalReached ? NSColor.systemGreen : NSColor.controlAccentColor).cgColor
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.28)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            arcLayer.strokeEnd = clamped
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arcLayer.strokeEnd = clamped
            CATransaction.commit()
        }
    }
}

/// Root container view that notifies the controller on layout/resize so all floating islands
/// clamp cleanly while preserving a >=260 pt middle drawing corridor!
@MainActor
private final class WorkspaceRootView: NSView {
    var onLayout: (() -> Void)?
    private var isUpdatingLayout = false

    override func layout() {
        if !isUpdatingLayout {
            isUpdatingLayout = true
            onLayout?()
            isUpdatingLayout = false
        }
        super.layout()
    }
}

/// Unified macOS 27 Liquid Glass Canvas-First Workspace:
/// - Full-window edge-to-edge Infinite Vector Canvas (`.fullSizeContentView`, transparent titlebar, zero opaque toolbar strip!)
/// - Floating Liquid Glass Islands over the canvas (all independently horizontally resizable!):
///   1. Top-Left Island: Multi-tab MathAcademy (`academyIslandView`, `.right` resize edge)
///   2. Optional Top-Right Island: Live Right-Pinned Reference Tab (`rightReferenceIslandView`, `.left` resize edge, zero-reload!)
///   3. Dockable Bottom Island: Apple Scientific Calculator (`calculatorIslandView`, snaps Left ↔ Right with 1 click / `⌃⌥⌘K`!)
/// - Unified Floating Top Liquid Glass Capsules (`height = 30 pt`, `cornerRadius = 15 pt`, dead-level with macOS traffic lights!):
///   - Top-Left pill: `‹ › ↻ | RU EN | 🌙 🔑`
///   - Top-Right pills: `[ ƒ(x) Калькулятор | ✂ Фрагмент ]` · `[ 📁 Урок ▾ | + ]` · `[ ∑ | 100% ▾ ]`
@MainActor
final class WorkspaceWindowController: NSWindowController, NSWindowDelegate {
    private let settings: AppSettings
    private let cache: TranslationCache
    private let calcVM = CalculatorViewModel()

    private var rootVC: NSViewController!
    private var rootView: WorkspaceRootView!

    private(set) var academyTabsVC: AcademyTabsViewController!
    private(set) var pinnedReferenceVC: PinnedReferenceTabViewController!
    private(set) var aiAssistantVC: AIAssistantViewController!
    private(set) var calcHostVC: NSHostingController<CalculatorPanelView>!
    private(set) var boardVC: CanvasWorkspaceViewController!

    // Floating Liquid Glass Islands
    private(set) var academyIslandView: FloatingIslandView!
    private(set) var rightReferenceIslandView: FloatingIslandView!
    private(set) var aiAssistantIslandView: FloatingIslandView!
    private(set) var calculatorIslandView: FloatingIslandView!

    // Left MathAcademy constraints
    private var academyTopConstraint: NSLayoutConstraint!
    private var academyWidthConstraint: NSLayoutConstraint!
    private var academyBottomToCalcConstraint: NSLayoutConstraint!
    private var academyBottomToRootConstraint: NSLayoutConstraint!

    // Right-Pinned Reference Tab constraints
    private var refTopConstraint: NSLayoutConstraint!
    private var refWidthConstraint: NSLayoutConstraint!
    private var refBottomToCalcConstraint: NSLayoutConstraint!
    private var refBottomToAIConstraint: NSLayoutConstraint!
    private var refBottomToRootConstraint: NSLayoutConstraint!

    // Right AI Assistant Island (ChatGPT / Gemini) constraints
    private var aiTopConstraint: NSLayoutConstraint!
    private var aiWidthConstraint: NSLayoutConstraint!
    private var aiHeightConstraint: NSLayoutConstraint!
    private var aiBottomToCalcConstraint: NSLayoutConstraint!
    private var aiBottomToRootConstraint: NSLayoutConstraint!

    // Dockable Calculator constraints (Left <-> Right)
    private var calcLeadingConstraint: NSLayoutConstraint!
    private var calcTrailingConstraint: NSLayoutConstraint!
    private var calcWidthConstraint: NSLayoutConstraint!
    private var calcHeightConstraint: NSLayoutConstraint!

    // Drag baselines (user preferences are ONLY persisted on explicit drag, never overwritten by narrow window clamping!)
    private var dragStartAcademyWidth: CGFloat = 500
    private var dragStartRefWidth: CGFloat = 420
    private var dragStartAIWidth: CGFloat = 420
    private var dragStartAISplitHeight: CGFloat = 400
    private var dragStartCalcWidth: CGFloat = 460
    private var dragStartCalcHeight: CGFloat = 316

    // Right-pinned tab return metadata
    private var pinnedTabOriginalIndex: Int = 1
    private weak var lastActiveWebTab: AcademyWebViewController?

    // Unified Floating Top Liquid Glass Capsules (height = 30, cornerRadius = 15)
    private(set) var topLeftGlassPill: NSView!
    private(set) var topProgressGlassPill: NSView!
    private(set) var topToolsGlassPill: NSView!
    private(set) var topBoardGlassPill: NSView!
    private var topLeftTopConstraint: NSLayoutConstraint!
    private var topLeftLeadingConstraint: NSLayoutConstraint!
    private var topProgressTopConstraint: NSLayoutConstraint!
    private var topBoardTopConstraint: NSLayoutConstraint!
    private var topToolsTopConstraint: NSLayoutConstraint!
    private var topNormalRightPillsConstraints: [NSLayoutConstraint] = []

    private var backButton: NSButton!
    private var forwardButton: NSButton!
    private var reloadButton: NSButton!
    private var ruButton: GlassPillButton!
    private var enButton: GlassPillButton!
    private var darkButton: NSButton!
    private var keyButton: NSButton!
    private var progressRingView: ProgressRingBadgeView!
    private(set) var progressButton: GlassPillButton!
    private var progressPopover: NSPopover?
    private var aiButton: GlassPillButton!
    private var calcButton: GlassPillButton!
    private var snipButton: GlassPillButton!
    private var boardLibraryButton: GlassPillButton!
    private var newBoardButton: NSButton!
    private var libraryPopover: NSPopover?

    private var settingsSheetWindow: NSWindow?
    private var shortcutMonitor: Any?

    var hasRightPinnedTab: Bool { pinnedReferenceVC?.pinnedTab != nil }
    var isAIAssistantVisible: Bool { settings.isAIAssistantOpen && boardVC?.formulaPresentation == .collapsed }

    init(settings: AppSettings, cache: TranslationCache) {
        self.settings = settings
        self.cache = cache

        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1460, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "AcademyDesk"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbar = NSToolbar(identifier: "AcademyDeskUnifiedTransparentBar")
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 820, height: 540)
        window.maxSize = NSSize(width: 10000, height: 10000)
        if !settings.isTestInstance {
            window.setFrameAutosaveName("AcademyDeskMainWindowV3")
        }
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self

        setupFloatingIslandsWorkspace(in: window)
        applyWholeWindowDarkMode(settings.isDarkMode, syncWebView: false)
        installGlobalWindowShortcuts()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        if let m = shortcutMonitor { NSEvent.removeMonitor(m) }
    }

    // MARK: - Unified Floating Liquid Glass Workspace Hierarchy

    private func setupFloatingIslandsWorkspace(in window: NSWindow) {
        let vc = NSViewController()
        let rv = WorkspaceRootView(frame: NSRect(x: 0, y: 0, width: 1460, height: 900))
        rv.wantsLayer = true
        rv.onLayout = { [weak self] in
            self?.clampIslandsAndSyncCanvas()
        }
        vc.view = rv
        self.rootVC = vc
        self.rootView = rv

        // 0. Full-window edge-to-edge Infinite Vector Canvas (hosts its own drag strip BELOW its floating controls!)
        boardVC = CanvasWorkspaceViewController(settings: settings)
        boardVC.onLibraryStateChanged = { [weak self] in
            self?.updateBoardLibraryButtonUI()
        }
        boardVC.onFormulaPresentationChanged = { [weak self] _ in
            guard let self else { return }
            self.syncRightColumnVisibility(animated: false)
            self.updateBoardLibraryButtonUI()
            self.applyCalculatorDockAndModeLayout(animated: false)
        }
        boardVC.shouldIgnoreEscapeForSnip = { [weak self] in
            guard let self else { return false }
            return self.academyTabsVC.isAnySnipActive || (self.pinnedReferenceVC.pinnedTab?.isSnipActive == true)
        }
        vc.addChild(boardVC)
        boardVC.view.translatesAutoresizingMaskIntoConstraints = false
        rv.addSubview(boardVC.view)
        NSLayoutConstraint.activate([
            boardVC.view.topAnchor.constraint(equalTo: rv.topAnchor),
            boardVC.view.bottomAnchor.constraint(equalTo: rv.bottomAnchor),
            boardVC.view.leadingAnchor.constraint(equalTo: rv.leadingAnchor),
            boardVC.view.trailingAnchor.constraint(equalTo: rv.trailingAnchor)
        ])

        // 1. Floating Liquid Glass Islands (Left MathAcademy, Right-Pinned Reference, Dockable Calculator)
        buildFloatingIslands(in: rv, parentVC: vc)

        // 2. Unified Floating Top Liquid Glass Control Pills (dead-level with macOS traffic lights!)
        buildTopLeftGlassPill(in: rv)
        buildTopProgressGlassPill(in: rv)
        buildTopRightGlassPills(in: rv)

        window.contentViewController = vc
        syncRightColumnVisibility(animated: false)
        applyCalculatorDockAndModeLayout(animated: false)
        if settings.isAIAssistantOpen {
            aiAssistantVC.ensureActiveProviderLoaded()
        }
        updateBoardLibraryButtonUI()
        updateWebNavUI()
        updateCalcButtonUI()
        updateStudyProgressUI(animated: false)
    }

    private func buildFloatingIslands(in root: NSView, parentVC: NSViewController) {
        // Island 1 (Top-Left): MathAcademy multi-tab browser
        academyTabsVC = AcademyTabsViewController(settings: settings, cache: cache)
        academyTabsVC.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsSheet()
        }
        academyTabsVC.onActiveTabStateChanged = { [weak self] in
            guard let self else { return }
            self.lastActiveWebTab = self.academyTabsVC.activeTab
            self.updateWebNavUI()
            self.updateLangSegmentUI()
        }
        academyTabsVC.onStudyProgressUpdated = { [weak self] _ in
            self?.updateStudyProgressUI(animated: true)
        }
        academyTabsVC.onPinTabToRightRequested = { [weak self] tab in
            self?.pinTabToRight(tab)
        }
        academyTabsVC.hasRightPinnedTab = { [weak self] in
            self?.hasRightPinnedTab ?? false
        }
        parentVC.addChild(academyTabsVC)

        academyIslandView = FloatingIslandView(resizeEdge: .right, allowsVerticalTopResize: false)
        academyIslandView.translatesAutoresizingMaskIntoConstraints = false
        academyIslandView.setEmbeddedView(academyTabsVC.view)
        academyIslandView.onHorizontalResizeBegan = { [weak self] in
            guard let self else { return }
            self.dragStartAcademyWidth = self.academyWidthConstraint.constant
        }
        academyIslandView.onHorizontalResizeChanged = { [weak self] delta in
            guard let self else { return }
            let next = max(256, self.dragStartAcademyWidth + delta)
            self.settings.academyIslandWidth = Double(next)
            self.clampIslandsAndSyncCanvas()
        }
        root.addSubview(academyIslandView)

        // Island 2 (Top-Right, Optional): Right-Pinned Reference Tab (live zero-reload WKWebView!)
        pinnedReferenceVC = PinnedReferenceTabViewController()
        pinnedReferenceVC.onUnpinRequested = { [weak self] in
            self?.unpinRightTabToLeft()
        }
        pinnedReferenceVC.onCloseRequested = { [weak self] in
            self?.closeRightPinnedTab()
        }
        pinnedReferenceVC.onHeaderInteracted = { [weak self] in
            guard let self else { return }
            self.lastActiveWebTab = self.pinnedReferenceVC.pinnedTab
        }
        parentVC.addChild(pinnedReferenceVC)

        rightReferenceIslandView = FloatingIslandView(resizeEdge: .left, allowsVerticalTopResize: false)
        rightReferenceIslandView.translatesAutoresizingMaskIntoConstraints = false
        rightReferenceIslandView.setEmbeddedView(pinnedReferenceVC.view)
        rightReferenceIslandView.isHidden = true
        rightReferenceIslandView.onHorizontalResizeBegan = { [weak self] in
            guard let self else { return }
            self.dragStartRefWidth = self.refWidthConstraint.constant
        }
        rightReferenceIslandView.onHorizontalResizeChanged = { [weak self] delta in
            guard let self else { return }
            let next = max(256, self.dragStartRefWidth + delta)
            self.settings.referenceIslandWidth = Double(next)
            self.clampIslandsAndSyncCanvas()
        }
        root.addSubview(rightReferenceIslandView)

        // Island 2B (Right Full-Height OR Bottom-Right Split): Live AI Assistant (ChatGPT & Gemini with native OAuth!)
        aiAssistantVC = AIAssistantViewController(settings: settings)
        aiAssistantVC.onCloseRequested = { [weak self] in
            self?.setAIAssistantOpen(false, animated: true)
        }
        parentVC.addChild(aiAssistantVC)

        aiAssistantIslandView = FloatingIslandView(resizeEdge: .left, allowsVerticalTopResize: true)
        aiAssistantIslandView.translatesAutoresizingMaskIntoConstraints = false
        aiAssistantIslandView.setEmbeddedView(aiAssistantVC.view)
        aiAssistantIslandView.isHidden = !settings.isAIAssistantOpen
        aiAssistantIslandView.onHorizontalResizeBegan = { [weak self] in
            guard let self else { return }
            self.dragStartAIWidth = self.aiWidthConstraint.constant
        }
        aiAssistantIslandView.onHorizontalResizeChanged = { [weak self] delta in
            guard let self else { return }
            let next = max(280, self.dragStartAIWidth + delta)
            self.settings.aiIslandWidth = Double(next)
            self.clampIslandsAndSyncCanvas()
        }
        aiAssistantIslandView.onVerticalResizeBegan = { [weak self] in
            guard let self else { return }
            self.dragStartAISplitHeight = self.aiHeightConstraint.constant
        }
        aiAssistantIslandView.onVerticalResizeChanged = { [weak self] dy in
            guard let self else { return }
            let totalH = self.rootView.bounds.height
            let islandsTop = self.computeTrafficLightMetrics().topOffset + 40
            let maxH = max(220, totalH - islandsTop - 190)
            let nextH = max(200, min(maxH, self.dragStartAISplitHeight + dy))
            self.settings.aiIslandSplitHeight = Double(nextH)
            self.aiHeightConstraint.constant = nextH
            self.clampIslandsAndSyncCanvas()
        }
        root.addSubview(aiAssistantIslandView)

        // Island 3 (Bottom-Left OR Bottom-Right): Apple Scientific Calculator (independent width + left/right dock toggle!)
        let calcView = CalculatorPanelView(
            vm: calcVM,
            settings: settings,
            onSetMode: { [weak self] mode in self?.setCalculatorMode(mode) },
            onToggleDockSide: { [weak self] in self?.toggleCalculatorDockSideAction() }
        )
        calcHostVC = NSHostingController(rootView: calcView)
        calcHostVC.sizingOptions = []
        parentVC.addChild(calcHostVC)

        let initialCalcEdge: IslandResizeEdge = (settings.calculatorDockSide == .left) ? .right : .left
        calculatorIslandView = FloatingIslandView(resizeEdge: initialCalcEdge, allowsVerticalTopResize: true)
        calculatorIslandView.translatesAutoresizingMaskIntoConstraints = false
        calculatorIslandView.setEmbeddedView(calcHostVC.view)
        calculatorIslandView.onHorizontalResizeBegan = { [weak self] in
            guard let self else { return }
            self.dragStartCalcWidth = self.calcWidthConstraint.constant
        }
        calculatorIslandView.onHorizontalResizeChanged = { [weak self] delta in
            guard let self else { return }
            let next = max(280, self.dragStartCalcWidth + delta)
            self.settings.calculatorIslandWidth = Double(next)
            self.clampIslandsAndSyncCanvas()
        }
        calculatorIslandView.onVerticalResizeBegan = { [weak self] in
            guard let self else { return }
            self.dragStartCalcHeight = self.calcHeightConstraint.constant
        }
        calculatorIslandView.onVerticalResizeChanged = { [weak self] dy in
            guard let self else { return }
            guard self.settings.calculatorMode == .scientific else { return }
            let totalH = self.rootView.bounds.height
            let maxH = max(250, min(460, totalH - 280))
            let nextH = max(250, min(maxH, self.dragStartCalcHeight + dy))
            self.settings.scientificCalcHeight = Double(nextH)
            self.calcHeightConstraint.constant = nextH
            self.clampIslandsAndSyncCanvas()
        }
        root.addSubview(calculatorIslandView)

        academyTopConstraint = academyIslandView.topAnchor.constraint(equalTo: root.topAnchor, constant: 42)
        academyWidthConstraint = academyIslandView.widthAnchor.constraint(equalToConstant: CGFloat(settings.academyIslandWidth))
        academyBottomToCalcConstraint = academyIslandView.bottomAnchor.constraint(equalTo: calculatorIslandView.topAnchor, constant: -10)
        academyBottomToRootConstraint = academyIslandView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)

        refTopConstraint = rightReferenceIslandView.topAnchor.constraint(equalTo: root.topAnchor, constant: 48)
        refWidthConstraint = rightReferenceIslandView.widthAnchor.constraint(equalToConstant: CGFloat(settings.referenceIslandWidth))
        refBottomToCalcConstraint = rightReferenceIslandView.bottomAnchor.constraint(equalTo: calculatorIslandView.topAnchor, constant: -10)
        refBottomToAIConstraint = rightReferenceIslandView.bottomAnchor.constraint(equalTo: aiAssistantIslandView.topAnchor, constant: -10)
        refBottomToRootConstraint = rightReferenceIslandView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)

        aiTopConstraint = aiAssistantIslandView.topAnchor.constraint(equalTo: root.topAnchor, constant: 48)
        aiWidthConstraint = aiAssistantIslandView.widthAnchor.constraint(equalToConstant: CGFloat(settings.aiIslandWidth))
        aiHeightConstraint = aiAssistantIslandView.heightAnchor.constraint(equalToConstant: CGFloat(settings.aiIslandSplitHeight))
        aiBottomToCalcConstraint = aiAssistantIslandView.bottomAnchor.constraint(equalTo: calculatorIslandView.topAnchor, constant: -10)
        aiBottomToRootConstraint = aiAssistantIslandView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)

        calcLeadingConstraint = calculatorIslandView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12)
        calcTrailingConstraint = calculatorIslandView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12)
        calcWidthConstraint = calculatorIslandView.widthAnchor.constraint(equalToConstant: CGFloat(settings.calculatorIslandWidth))
        calcHeightConstraint = calculatorIslandView.heightAnchor.constraint(equalToConstant: CGFloat(settings.scientificCalcHeight))

        NSLayoutConstraint.activate([
            academyTopConstraint,
            academyIslandView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            academyWidthConstraint,

            refTopConstraint,
            rightReferenceIslandView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            refWidthConstraint,

            aiAssistantIslandView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            aiWidthConstraint,

            calculatorIslandView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            calcWidthConstraint,
            calcHeightConstraint
        ])
    }

    // MARK: - Live Right-Pinned Reference Tab & AI Assistant Operations (Zero Reload!)

    func pinTabToRight(_ tab: AcademyWebViewController, animated: Bool = true) {
        // If already pinned on the right, do nothing
        if pinnedReferenceVC.pinnedTab?.tabID == tab.tabID { return }

        // Check swap eligibility BEFORE detaching right tab so 1-left + 1-right swap ALWAYS succeeds!
        let hasExistingRight = (pinnedReferenceVC.pinnedTab != nil)
        guard let detachedIdx = academyTabsVC.detachTabForPin(tab, allowEmptyLeft: hasExistingRight) else {
            return
        }

        let previousPinned = pinnedReferenceVC.detachTab()
        let previousReturnIdx = pinnedTabOriginalIndex

        // If swapping with a previously pinned right tab, return the previous tab cleanly to the left strip!
        if let previousPinned {
            academyTabsVC.reinsertPinnedTab(previousPinned, at: previousReturnIdx, select: academyTabsVC.tabs.isEmpty)
        }

        pinnedTabOriginalIndex = detachedIdx
        tab.onTitleOrNavChanged = { [weak self] in
            self?.pinnedReferenceVC.refreshHeader()
        }
        tab.onRequestNewTab = { [weak self] targetURL, cfg in
            self?.academyTabsVC.openNewTab(url: targetURL, configuration: cfg, select: true)
        }
        tab.onRequestCloseTab = { [weak self] _ in
            self?.closeRightPinnedTab()
        }
        pinnedReferenceVC.attachTab(tab)
        pinnedReferenceVC.applyDarkMode(settings.isDarkMode)
        lastActiveWebTab = tab

        // If Formula Peek was occupying the top-right slot, collapse Peek cleanly first
        if boardVC.isPeekingFormulas {
            boardVC.collapseFormulaPeek(animated: false)
        }
        // If both AI + Calculator were on the right, dock Calculator cleanly to the left so all 4 islands fit!
        if settings.isAIAssistantOpen && settings.calculatorMode != .collapsed && settings.calculatorDockSide == .right {
            settings.calculatorDockSide = .left
        }

        academyTabsVC.rebuildTabBar()
        let wasHidden = rightReferenceIslandView.isHidden
        syncRightColumnVisibility(animated: false)
        applyCalculatorDockAndModeLayout(animated: animated)
        if wasHidden && animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateIslandContentAppear(pinnedReferenceVC.view)
        }
    }

    func unpinRightTabToLeft(animated: Bool = true) {
        guard let tab = pinnedReferenceVC.detachTab() else { return }
        academyTabsVC.reinsertPinnedTab(tab, at: pinnedTabOriginalIndex, select: false)
        lastActiveWebTab = academyTabsVC.activeTab
        syncRightColumnVisibility(animated: false)
        applyCalculatorDockAndModeLayout(animated: animated)
    }

    func closeRightPinnedTab(animated: Bool = true) {
        guard let tab = pinnedReferenceVC.detachTab() else { return }
        tab.detachAndStop()
        lastActiveWebTab = academyTabsVC.activeTab
        academyTabsVC.rebuildTabBar()
        syncRightColumnVisibility(animated: false)
        applyCalculatorDockAndModeLayout(animated: animated)
    }

    @objc func togglePinActiveTabRightAction() {
        if let pinned = pinnedReferenceVC.pinnedTab,
           lastActiveWebTab?.tabID == pinned.tabID {
            unpinRightTabToLeft()
            return
        }
        if let active = academyTabsVC.activeTab {
            if academyTabsVC.tabs.count > 1 || hasRightPinnedTab {
                pinTabToRight(active)
            }
        }
    }

    @objc func toggleAIAssistantAction() {
        setAIAssistantOpen(!settings.isAIAssistantOpen, animated: true)
    }

    func setAIAssistantOpen(_ open: Bool, provider: AIAssistantProvider? = nil, animated: Bool = true) {
        if let provider {
            aiAssistantVC.selectProvider(provider, animated: false)
        }
        let wasHidden = aiAssistantIslandView.isHidden
        settings.isAIAssistantOpen = open
        if open {
            aiAssistantVC.ensureActiveProviderLoaded()
            // Collapse Formula Peek if it occupied the right slot
            if boardVC.isPeekingFormulas {
                boardVC.collapseFormulaPeek(animated: false)
            }
            // If both Reference Tab and Calculator are on the right, gently move Calculator left so Reference + AI split cleanly!
            if hasRightPinnedTab && settings.calculatorMode != .collapsed && settings.calculatorDockSide == .right {
                settings.calculatorDockSide = .left
            }
        }
        syncRightColumnVisibility(animated: false)
        applyCalculatorDockAndModeLayout(animated: animated)
        updateCalcButtonUI()
        if open && wasHidden && animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateIslandContentAppear(aiAssistantVC.view)
        }
    }

    private func animateIslandContentAppear(_ contentView: NSView) {
        contentView.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            contentView.animator().alphaValue = 1
        }
    }

    private func syncRightColumnVisibility(animated: Bool) {
        let collapsedFormulas = (boardVC?.formulaPresentation == .collapsed)
        let showRef = hasRightPinnedTab && collapsedFormulas
        let showAI = settings.isAIAssistantOpen && collapsedFormulas
        rightReferenceIslandView?.isHidden = !showRef
        aiAssistantIslandView?.isHidden = !showAI
    }

    // MARK: - Responsive Corridor Clamping & Traffic-Light Alignment Math

    private func computeTrafficLightMetrics() -> (topOffset: CGFloat, leadingAfterZoom: CGFloat) {
        let pillH: CGFloat = 30
        guard let win = window,
              let closeBtn = win.standardWindowButton(.closeButton),
              let zoomBtn = win.standardWindowButton(.zoomButton),
              closeBtn.superview != nil,
              rootView.bounds.height > 100 else {
            return (10, 78)
        }
        let closeInRoot = rootView.convert(closeBtn.bounds, from: closeBtn)
        let zoomInRoot = rootView.convert(zoomBtn.bounds, from: zoomBtn)
        // AppKit non-flipped rootView: top distance = bounds.height - rect.midY
        let centerFromTop = rootView.bounds.height - closeInRoot.midY
        let topOffset = max(8, min(16, (centerFromTop - pillH * 0.5).rounded()))
        let leadingAfterZoom = max(68, min(100, (zoomInRoot.maxX + 12).rounded()))
        return (topOffset, leadingAfterZoom)
    }

    private func clampIslandsAndSyncCanvas() {
        guard rootView != nil, academyWidthConstraint != nil, calcWidthConstraint != nil else { return }
        let W = max(820, rootView.bounds.width)
        let H = max(540, rootView.bounds.height)

        // 1. Align ALL floating top pills dead-level with actual macOS traffic lights!
        let (topOffset, leadingAfterZoom) = computeTrafficLightMetrics()
        topLeftTopConstraint?.constant = topOffset
        topLeftLeadingConstraint?.constant = leadingAfterZoom
        topProgressTopConstraint?.constant = topOffset
        topBoardTopConstraint?.constant = topOffset
        topToolsTopConstraint?.constant = topOffset

        let islandsTop = topOffset + 30 + 10
        academyTopConstraint?.constant = islandsTop
        refTopConstraint?.constant = islandsTop
        aiTopConstraint?.constant = islandsTop

        // 2. Proportional corridor clamping guaranteeing >=260 pt continuous canvas corridor!
        let calcVisible = (settings.calculatorMode != .collapsed)
        let calcOnLeft = calcVisible && (settings.calculatorDockSide == .left)
        let calcOnRight = calcVisible && (settings.calculatorDockSide == .right)
        let refVisible = hasRightPinnedTab && !rightReferenceIslandView.isHidden
        let aiVisible = settings.isAIAssistantOpen && !aiAssistantIslandView.isHidden

        let leftOccupied = true // MathAcademy island is always visible on the left
        let rightOccupied = refVisible || aiVisible || calcOnRight

        let leftMargin: CGFloat = leftOccupied ? 12 : 0
        let rightMargin: CGFloat = rightOccupied ? 12 : 0
        let minCorridor: CGFloat = 260
        let budget = max(280, W - minCorridor - leftMargin - rightMargin)

        let minLeft: CGFloat = calcOnLeft ? 280 : 256
        let minRight: CGFloat = (calcOnRight || aiVisible) ? 280 : (refVisible ? 256 : 0)

        let wantAcademy = max(256, CGFloat(settings.academyIslandWidth))
        let wantRef = refVisible ? max(256, CGFloat(settings.referenceIslandWidth)) : 0
        let wantAI = aiVisible ? max(280, CGFloat(settings.aiIslandWidth)) : 0
        let wantCalc = calcVisible ? max(280, CGFloat(settings.calculatorIslandWidth)) : 0

        let wantLeft = max(minLeft, max(wantAcademy, calcOnLeft ? wantCalc : 0))
        let wantRight = rightOccupied ? max(minRight, max(wantRef, max(wantAI, calcOnRight ? wantCalc : 0))) : 0

        let extra = (wantLeft - minLeft) + (wantRight - minRight)
        let availableExtra = max(0, budget - minLeft - minRight)
        let scale: CGFloat = extra > 0 ? min(1.0, availableExtra / extra) : 0

        let capLeft = minLeft + floor((wantLeft - minLeft) * scale)
        let capRight = rightOccupied ? (minRight + floor((wantRight - minRight) * scale)) : 0

        let finalAcademyW = max(256, min(capLeft, wantAcademy)).rounded()
        academyWidthConstraint.constant = finalAcademyW

        let finalRefW = refVisible ? max(256, min(capRight, wantRef)).rounded() : 0
        if refVisible {
            refWidthConstraint.constant = finalRefW
        }

        let finalAIW = aiVisible ? max(280, min(capRight, wantAI)).rounded() : 0
        if aiVisible {
            aiWidthConstraint.constant = finalAIW
        }

        let calcCap = calcOnLeft ? capLeft : capRight
        let finalCalcW = calcVisible ? max(280, min(calcCap, wantCalc)).rounded() : 0
        if calcVisible {
            calcWidthConstraint.constant = finalCalcW
        }

        var finalCalcH: CGFloat = 0
        if settings.calculatorMode == .scientific {
            let maxCalcH = max(250, min(460, H - 280))
            finalCalcH = max(250, min(maxCalcH, CGFloat(settings.scientificCalcHeight).rounded()))
            calcHeightConstraint.constant = finalCalcH
        } else if settings.calculatorMode == .compact {
            finalCalcH = 88
            calcHeightConstraint.constant = finalCalcH
        }

        // Clamp vertical AI split height when Reference Tab + AI share the right column (without mutating user's saved height!)
        if refVisible && aiVisible {
            let availRightH = max(360, H - islandsTop - 12 - 10)
            let maxAIH = max(180, availRightH - 180)
            let clampedAIH = max(180, min(maxAIH, CGFloat(settings.aiIslandSplitHeight).rounded()))
            aiHeightConstraint.constant = clampedAIH
        }

        // 3. Pass EXACT top & bottom obstructions to CanvasWorkspaceViewController (Tool Dock, Formula Peek, Snip!)
        let topLeftObs = finalAcademyW + 12
        let bottomLeftObs = (calcOnLeft ? finalCalcW : finalAcademyW) + 12
        let bottomRightObs: CGFloat
        if calcOnRight {
            bottomRightObs = finalCalcW + 12
        } else if aiVisible {
            bottomRightObs = finalAIW + 12
        } else if refVisible {
            bottomRightObs = finalRefW + 12
        } else {
            bottomRightObs = 0
        }
        let peekMaxH: CGFloat? = calcOnRight ? max(160, H - islandsTop - finalCalcH - 22) : nil

        boardVC?.updateCanvasObstructions(
            topLeft: topLeftObs,
            bottomLeft: bottomLeftObs,
            bottomRight: bottomRightObs,
            peekMaxHeight: peekMaxH,
            topBarTop: topOffset
        )

        // Compact labels on narrow windows so top glass capsules never collide
        let compactTop = W < 1160
        aiButton?.title = compactTop ? "" : " AI"
        calcButton?.title = compactTop ? "" : " Калькулятор"
        snipButton?.title = compactTop ? "" : " Фрагмент"
        topProgressGlassPill?.isHidden = W < 910
    }

    // MARK: - Unified Floating Top Liquid Glass Capsules (height = 30, cornerRadius = 15)

    private func makeIconPillButton(symbol: String, tooltip: String, action: Selector) -> GlassPillButton {
        let btn = GlassPillButton()
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 13
        btn.layer?.cornerCurve = .circular
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.imagePosition = .imageOnly
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 26),
            btn.heightAnchor.constraint(equalToConstant: 26)
        ])
        return btn
    }

    private func makeLabelPillButton(title: String, symbol: String, tooltip: String, action: Selector) -> GlassPillButton {
        let btn = GlassPillButton()
        btn.horizontalPadding = 8
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 13
        btn.layer?.cornerCurve = .continuous
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.imagePosition = .imageLeading
        btn.imageHugsTitle = true
        btn.title = title
        btn.font = .systemFont(ofSize: 12, weight: .medium)
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return btn
    }

    private func buildTopLeftGlassPill(in root: NSView) {
        backButton = makeIconPillButton(symbol: "chevron.left", tooltip: "Назад (⌘[)", action: #selector(webBackAction))
        forwardButton = makeIconPillButton(symbol: "chevron.right", tooltip: "Вперёд (⌘])", action: #selector(webForwardAction))
        reloadButton = makeIconPillButton(symbol: "arrow.clockwise", tooltip: "Обновить страницу (⌘R)", action: #selector(reloadActiveTabAction))

        ruButton = GlassPillButton()
        ruButton.horizontalPadding = 7
        ruButton.isBordered = false
        ruButton.wantsLayer = true
        ruButton.layer?.cornerRadius = 11
        ruButton.layer?.cornerCurve = .continuous
        ruButton.title = "RU"
        ruButton.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        ruButton.toolTip = "Включить перевод MathAcademy (⌘⇧T / ⌥⇧T)"
        ruButton.target = self
        ruButton.action = #selector(selectRussianAction)
        ruButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            ruButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 34),
            ruButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        enButton = GlassPillButton()
        enButton.horizontalPadding = 7
        enButton.isBordered = false
        enButton.wantsLayer = true
        enButton.layer?.cornerRadius = 11
        enButton.layer?.cornerCurve = .continuous
        enButton.title = "EN"
        enButton.font = .systemFont(ofSize: 11, weight: .semibold)
        enButton.toolTip = "Оригинал MathAcademy на английском (⌘⇧T / ⌥⇧T)"
        enButton.target = self
        enButton.action = #selector(selectEnglishAction)
        enButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            enButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            enButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        darkButton = makeIconPillButton(symbol: "moon.fill", tooltip: "Тёмная / светлая тема на всё окно (⌘⇧D / ⌥⇧D)", action: #selector(toggleDarkModeAction))
        keyButton = makeIconPillButton(symbol: "key", tooltip: "Ключ API DeepSeek, модель, кэш и папка досок (⌘,)", action: #selector(openSettingsSheet))

        let div1 = GlassChromeFactory.makeDivider()
        let div2 = GlassChromeFactory.makeDivider()
        let stack = NSStackView(views: [
            backButton, forwardButton, reloadButton,
            div1,
            ruButton, enButton,
            div2,
            darkButton, keyButton
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.setCustomSpacing(5, after: reloadButton)
        stack.setCustomSpacing(5, after: div1)
        stack.setCustomSpacing(5, after: enButton)
        stack.setCustomSpacing(5, after: div2)
        stack.translatesAutoresizingMaskIntoConstraints = false

        topLeftGlassPill = GlassChromeFactory.makeCapsule(
            containing: stack,
            height: 30,
            verticalPad: 2,
            leadingPad: 5,
            trailingPad: 5,
            interactive: true
        )
        root.addSubview(topLeftGlassPill)

        topLeftTopConstraint = topLeftGlassPill.topAnchor.constraint(equalTo: root.topAnchor, constant: 4)
        topLeftLeadingConstraint = topLeftGlassPill.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 78)
        NSLayoutConstraint.activate([
            topLeftTopConstraint,
            topLeftLeadingConstraint,
            topLeftGlassPill.heightAnchor.constraint(equalToConstant: 30)
        ])

        updateLangSegmentUI()
        updateDarkButtonUI()
        updateKeyButtonUI()
    }

    private func buildTopProgressGlassPill(in root: NSView) {
        let ring = ProgressRingBadgeView()
        ring.translatesAutoresizingMaskIntoConstraints = false
        progressRingView = ring

        let btn = GlassPillButton()
        btn.horizontalPadding = 8
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 13
        btn.layer?.cornerCurve = .continuous
        btn.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        btn.title = "Прогресс"
        btn.toolTip = "Прогресс за сегодня и сводка курса Math Academy (парсится со страницы /learn без лишних запросов)"
        btn.target = self
        btn.action = #selector(toggleStudyProgressPopoverAction(_:))
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
        progressButton = btn

        let stack = NSStackView(views: [ring, btn])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        topProgressGlassPill = GlassChromeFactory.makeCapsule(
            containing: stack,
            height: 30,
            verticalPad: 2,
            leadingPad: 8,
            trailingPad: 4,
            interactive: true
        )
        root.addSubview(topProgressGlassPill)

        topProgressTopConstraint = topProgressGlassPill.topAnchor.constraint(equalTo: root.topAnchor, constant: 4)
        NSLayoutConstraint.activate([
            topProgressTopConstraint,
            topProgressGlassPill.leadingAnchor.constraint(equalTo: topLeftGlassPill.trailingAnchor, constant: 8),
            topProgressGlassPill.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    func updateStudyProgressUI(animated: Bool) {
        let snap = settings.studyProgress
        let title = snap?.compactPillTitle ?? "Прогресс"
        let isGoalDone = snap?.isDailyGoalReached ?? false
        let fg: NSColor
        if isGoalDone {
            fg = .systemGreen
        } else if snap?.hasAnyData == true {
            fg = settings.isDarkMode ? .white : NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1)
        } else {
            fg = .secondaryLabelColor
        }
        progressButton?.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: fg
            ]
        )
        progressRingView?.configure(
            progress: snap?.ringProgress ?? 0,
            goalReached: isGoalDone,
            isDark: settings.isDarkMode,
            animated: animated
        )
        // Live-refresh open popover if user is currently inspecting it
        if let pop = progressPopover, pop.isShown,
           let host = pop.contentViewController as? NSHostingController<StudyProgressPopoverView> {
            host.rootView = makeStudyProgressPopoverView()
        }
    }

    private func makeStudyProgressPopoverView() -> StudyProgressPopoverView {
        StudyProgressPopoverView(
            snapshot: settings.studyProgress,
            isDarkMode: settings.isDarkMode,
            onOpenLearn: { [weak self] in
                guard let self else { return }
                self.progressPopover?.close()
                self.progressPopover = nil
                self.academyTabsVC.activeTab?.goHome()
            }
        )
    }

    @objc func toggleStudyProgressPopoverAction(_ sender: NSButton) {
        if let pop = progressPopover, pop.isShown {
            pop.close()
            progressPopover = nil
            return
        }
        libraryPopover?.close()
        libraryPopover = nil

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let host = NSHostingController(rootView: makeStudyProgressPopoverView())
        pop.contentViewController = host
        let anchorView = topProgressGlassPill ?? sender
        let anchorRect = anchorView.convert(anchorView.bounds, to: self.rootView)
        pop.show(relativeTo: anchorRect, of: self.rootView, preferredEdge: .minY)
        progressPopover = pop
    }

    private func buildTopRightGlassPills(in root: NSView) {
        let libBtn = makeLabelPillButton(
            title: " Черновик ▾",
            symbol: "folder",
            tooltip: "Открыть библиотеку файлов и поиск по урокам (⌘O)",
            action: #selector(toggleBoardLibraryAction(_:))
        )
        libBtn.lineBreakMode = .byTruncatingMiddle
        libBtn.widthAnchor.constraint(lessThanOrEqualToConstant: 184).isActive = true
        boardLibraryButton = libBtn

        let addBtn = makeIconPillButton(symbol: "plus", tooltip: "Создать новый файл урока (⌘N)", action: #selector(newBoardAction))
        newBoardButton = addBtn

        let boardStack = NSStackView(views: [libBtn, GlassChromeFactory.makeDivider(), addBtn])
        boardStack.orientation = .horizontal
        boardStack.alignment = .centerY
        boardStack.spacing = 4
        boardStack.translatesAutoresizingMaskIntoConstraints = false
        topBoardGlassPill = GlassChromeFactory.makeCapsule(
            containing: boardStack,
            height: 30,
            verticalPad: 2,
            leadingPad: 5,
            trailingPad: 4,
            interactive: true
        )

        aiButton = makeLabelPillButton(
            title: " AI",
            symbol: "sparkles",
            tooltip: "Открыть / скрыть ChatGPT и Gemini справа (⌃⌘A)",
            action: #selector(toggleAIAssistantAction)
        )
        calcButton = makeLabelPillButton(
            title: " Калькулятор",
            symbol: "function",
            tooltip: "Показать / скрыть остров калькулятора (⌃⌘K — 3 режима)",
            action: #selector(toggleCalculatorButtonAction)
        )
        snipButton = makeLabelPillButton(
            title: " Фрагмент",
            symbol: "crop",
            tooltip: "Выделить график или условие в MathAcademy и вставить на доску (⌃⌘X)",
            action: #selector(snipToBoardAction)
        )

        let toolsStack = NSStackView(views: [
            aiButton, GlassChromeFactory.makeDivider(),
            calcButton, GlassChromeFactory.makeDivider(),
            snipButton
        ])
        toolsStack.orientation = .horizontal
        toolsStack.alignment = .centerY
        toolsStack.spacing = 4
        toolsStack.translatesAutoresizingMaskIntoConstraints = false
        topToolsGlassPill = GlassChromeFactory.makeCapsule(
            containing: toolsStack,
            height: 30,
            verticalPad: 2,
            leadingPad: 5,
            trailingPad: 5,
            interactive: true
        )

        setTopNormalRightPillsMounted(true)
        updateCalcButtonUI()
    }

    /// Mounts/unmounts top-right normal pills from `rootView` so macOS 27 `NSGlassEffectView` NEVER ghosts
    /// over the Formula Edit Mode banner!
    private func setTopNormalRightPillsMounted(_ mounted: Bool) {
        guard let rootView, let topBoardGlassPill, let topToolsGlassPill else { return }
        if mounted {
            guard topBoardGlassPill.superview == nil || topToolsGlassPill.superview == nil else { return }
            let topOffset = computeTrafficLightMetrics().topOffset
            if topBoardGlassPill.superview == nil { rootView.addSubview(topBoardGlassPill) }
            if topToolsGlassPill.superview == nil { rootView.addSubview(topToolsGlassPill) }
            topBoardGlassPill.isHidden = false
            topToolsGlassPill.isHidden = false
            topBoardGlassPill.alphaValue = 1
            topToolsGlassPill.alphaValue = 1

            let bt = topBoardGlassPill.topAnchor.constraint(equalTo: rootView.topAnchor, constant: topOffset)
            let tt = topToolsGlassPill.topAnchor.constraint(equalTo: rootView.topAnchor, constant: topOffset)
            topBoardTopConstraint = bt
            topToolsTopConstraint = tt
            topNormalRightPillsConstraints = [
                bt,
                topBoardGlassPill.trailingAnchor.constraint(equalTo: boardVC.topRightCanvasCapsule.leadingAnchor, constant: -8),
                topBoardGlassPill.heightAnchor.constraint(equalToConstant: 30),
                tt,
                topToolsGlassPill.trailingAnchor.constraint(equalTo: topBoardGlassPill.leadingAnchor, constant: -8),
                topToolsGlassPill.heightAnchor.constraint(equalToConstant: 30)
            ]
            NSLayoutConstraint.activate(topNormalRightPillsConstraints)
        } else {
            NSLayoutConstraint.deactivate(topNormalRightPillsConstraints)
            topNormalRightPillsConstraints.removeAll()
            topBoardTopConstraint = nil
            topToolsTopConstraint = nil
            topBoardGlassPill.removeFromSuperview()
            topToolsGlassPill.removeFromSuperview()
            topBoardGlassPill.isHidden = true
            topToolsGlassPill.isHidden = true
            topBoardGlassPill.alphaValue = 0
            topToolsGlassPill.alphaValue = 0
        }
    }

    // MARK: - Top Pill State Sync

    private func labelTextColor() -> NSColor {
        settings.isDarkMode
            ? NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
    }

    private func secondaryTextColor() -> NSColor {
        settings.isDarkMode
            ? NSColor(srgbRed: 0.65, green: 0.66, blue: 0.70, alpha: 1)
            : NSColor(srgbRed: 0.44, green: 0.45, blue: 0.49, alpha: 1)
    }

    private func updateWebNavUI() {
        let canBack = academyTabsVC?.canGoBack ?? false
        let canFwd = academyTabsVC?.canGoForward ?? false
        backButton?.isEnabled = canBack
        forwardButton?.isEnabled = canFwd
        backButton?.alphaValue = canBack ? 1.0 : 0.35
        forwardButton?.alphaValue = canFwd ? 1.0 : 0.35
        backButton?.contentTintColor = labelTextColor()
        forwardButton?.contentTintColor = labelTextColor()
        reloadButton?.contentTintColor = labelTextColor()
    }

    private func updateLangSegmentUI() {
        guard let ruButton, let enButton else { return }
        let ruOn = settings.isTranslationEnabled
        let activeBg = (settings.isDarkMode
            ? NSColor.white.withAlphaComponent(0.16)
            : NSColor.black.withAlphaComponent(0.10)).cgColor

        let ruTitle = (ruOn && settings.translationInFlight > 0) ? "RU·\(settings.translationInFlight)" : "RU"
        ruButton.attributedTitle = NSAttributedString(
            string: ruTitle,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: ruOn ? labelTextColor() : secondaryTextColor()
            ]
        )
        enButton.attributedTitle = NSAttributedString(
            string: "EN",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: !ruOn ? labelTextColor() : secondaryTextColor()
            ]
        )
        ruButton.layer?.backgroundColor = ruOn ? activeBg : NSColor.clear.cgColor
        enButton.layer?.backgroundColor = !ruOn ? activeBg : NSColor.clear.cgColor

        if !settings.translationError.isEmpty && ruOn {
            ruButton.toolTip = "Ошибка перевода: \(settings.translationError)"
        } else {
            ruButton.toolTip = "Включить перевод MathAcademy (⌘⇧T / ⌥⇧T)"
        }
    }

    private func updateDarkButtonUI() {
        guard let btn = darkButton else { return }
        let sym = settings.isDarkMode ? "moon.fill" : "sun.max.fill"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        btn.image = NSImage(systemSymbolName: sym, accessibilityDescription: "Тема")?.withSymbolConfiguration(cfg)
        btn.contentTintColor = settings.isDarkMode ? .controlAccentColor : labelTextColor()
    }

    private func updateKeyButtonUI() {
        guard let btn = keyButton else { return }
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        if settings.hasDeepSeekKey {
            btn.image = NSImage(systemSymbolName: "key", accessibilityDescription: "Ключ DeepSeek сохранён")?.withSymbolConfiguration(cfg)
            btn.contentTintColor = secondaryTextColor()
            btn.toolTip = "Настройки DeepSeek и папки досок (ключ сохранён в Keychain)"
        } else {
            btn.image = NSImage(systemSymbolName: "key.fill", accessibilityDescription: "Добавить ключ DeepSeek")?.withSymbolConfiguration(cfg)
            btn.contentTintColor = .systemOrange
            btn.toolTip = "Добавить ключ DeepSeek для перевода (⌘,)"
        }
    }

    private func updateCalcButtonUI() {
        if let aiBtn = aiButton {
            let aiOpen = settings.isAIAssistantOpen
            let aiTint: NSColor = aiOpen ? .controlAccentColor : secondaryTextColor()
            aiBtn.contentTintColor = aiTint
            aiBtn.attributedTitle = NSAttributedString(
                string: aiBtn.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: aiTint
                ]
            )
            aiBtn.layer?.backgroundColor = aiOpen
                ? NSColor.controlAccentColor.withAlphaComponent(settings.isDarkMode ? 0.18 : 0.12).cgColor
                : NSColor.clear.cgColor
        }

        guard let btn = calcButton else { return }
        let isOpen = (settings.calculatorMode != .collapsed)
        let tint: NSColor = isOpen ? .controlAccentColor : secondaryTextColor()
        btn.contentTintColor = tint
        btn.attributedTitle = NSAttributedString(
            string: btn.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: tint
            ]
        )
        btn.layer?.backgroundColor = isOpen
            ? NSColor.controlAccentColor.withAlphaComponent(settings.isDarkMode ? 0.18 : 0.12).cgColor
            : NSColor.clear.cgColor

        if let snipButton {
            let fg = labelTextColor()
            snipButton.contentTintColor = fg
            snipButton.attributedTitle = NSAttributedString(
                string: snipButton.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: fg
                ]
            )
        }
    }

    private func updateBoardLibraryButtonUI() {
        guard let btn = boardLibraryButton, let boardVC else { return }
        setTopNormalRightPillsMounted(!boardVC.isEditingFormulas)
        let title = boardVC.activeLessonEntry?.title ?? "Уроки"
        let fg = boardVC.isViewingFormulas ? secondaryTextColor() : labelTextColor()
        btn.contentTintColor = fg
        btn.attributedTitle = NSAttributedString(
            string: " \(title) ▾",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: fg
            ]
        )
        newBoardButton?.contentTintColor = labelTextColor()
    }

    // MARK: - Unified Single-Source Shortcuts

    private func installGlobalWindowShortcuts() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let win = self.window, event.window === win else { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // ⌘⇧F (KeyF = 3) -> toggle Floating Formula Peek / finish Edit
            if mods == [.command, .shift] && event.keyCode == 3 {
                if !event.isARepeat { self.toggleFormulasAction() }
                return nil
            }
            // ⌃⌘A (KeyA = 0) -> toggle Right AI Assistant (ChatGPT / Gemini)
            if mods == [.control, .command] && event.keyCode == 0 {
                if !event.isARepeat { self.toggleAIAssistantAction() }
                return nil
            }
            // ⌃⌘P (KeyP = 35) -> pin active tab right / unpin back to left
            if mods == [.control, .command] && event.keyCode == 35 {
                if !event.isARepeat { self.togglePinActiveTabRightAction() }
                return nil
            }
            // ⌃⌥⌘K (KeyK = 40) -> move Calculator island Left <-> Right
            if mods == [.control, .option, .command] && event.keyCode == 40 {
                if !event.isARepeat { self.toggleCalculatorDockSideAction() }
                return nil
            }
            // ⌥⇧D (KeyD = 2) -> Dark/Light Mode toggle
            if mods == [.option, .shift] && event.keyCode == 2 {
                if !event.isARepeat { self.toggleDarkModeAction() }
                return nil
            }
            // ⌥⇧T (KeyT = 17) -> Translation toggle
            if mods == [.option, .shift] && event.keyCode == 17 {
                if !event.isARepeat { self.toggleTranslationAction() }
                return nil
            }
            // ⌃Tab / ⌃⇧Tab -> cycle MathAcademy tabs
            if event.keyCode == 48 && mods == [.control] {
                self.academyTabsVC.selectNextTab()
                return nil
            }
            if event.keyCode == 48 && mods == [.control, .shift] {
                self.academyTabsVC.selectPreviousTab()
                return nil
            }
            // ⌘[ / ⌘] -> WebView back/forward
            if mods == [.command] && event.keyCode == 33 {
                self.targetWebTab()?.goBack()
                return nil
            }
            if mods == [.command] && event.keyCode == 30 {
                self.targetWebTab()?.goForward()
                return nil
            }
            // ⌘⇧[ / ⌘⇧] -> previous / next MathAcademy tab
            if mods == [.command, .shift] && event.keyCode == 33 {
                self.academyTabsVC.selectPreviousTab()
                return nil
            }
            if mods == [.command, .shift] && event.keyCode == 30 {
                self.academyTabsVC.selectNextTab()
                return nil
            }
            // ⌘1..⌘9 -> switch MathAcademy tabs directly
            if mods == [.command] {
                let digitKeyCodes: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
                if let tabIdx = digitKeyCodes[event.keyCode], tabIdx < self.academyTabsVC.tabs.count {
                    self.academyTabsVC.selectTab(at: tabIdx)
                    return nil
                }
            }
            return event
        }
    }

    private func targetWebTab() -> AcademyWebViewController? {
        if let pinned = pinnedReferenceVC?.pinnedTab,
           !rightReferenceIslandView.isHidden,
           let fr = window?.firstResponder as? NSView,
           fr.isDescendant(of: rightReferenceIslandView) {
            return pinned
        }
        if let last = lastActiveWebTab, last.view.window === window, !last.view.isHiddenOrHasHiddenAncestor {
            return last
        }
        return academyTabsVC.activeTab
    }

    // MARK: - Actions

    @objc private func webBackAction() { academyTabsVC.goBack() }
    @objc private func webForwardAction() { academyTabsVC.goForward() }

    @objc private func selectRussianAction() { setTranslationEnabled(true) }
    @objc private func selectEnglishAction() { setTranslationEnabled(false) }

    @objc func toggleTranslationAction() {
        setTranslationEnabled(!settings.isTranslationEnabled)
    }

    private func setTranslationEnabled(_ enabled: Bool) {
        settings.isTranslationEnabled = enabled
        if enabled && !settings.hasDeepSeekKey {
            openSettingsSheet()
        }
        academyTabsVC.applyTranslationEnabled(enabled)
        pinnedReferenceVC.pinnedTab?.applyTranslationEnabled(enabled)
        updateLangSegmentUI()
    }

    @objc func toggleDarkModeAction() {
        settings.isDarkMode.toggle()
        applyWholeWindowDarkMode(settings.isDarkMode, syncWebView: true)
    }

    func applyWholeWindowDarkMode(_ dark: Bool, syncWebView: Bool) {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        window?.appearance = appearance
        boardVC?.applyDarkMode(dark)
        academyIslandView?.applyDarkMode(dark)
        rightReferenceIslandView?.applyDarkMode(dark)
        aiAssistantIslandView?.applyDarkMode(dark)
        calculatorIslandView?.applyDarkMode(dark)
        pinnedReferenceVC?.applyDarkMode(dark)
        aiAssistantVC?.applyDarkMode(dark)
        if syncWebView {
            academyTabsVC?.applyDarkMode(dark)
            pinnedReferenceVC?.pinnedTab?.applyDarkMode(dark)
        } else {
            // Always update native tab strip chrome even when skipping JS page sync!
            academyTabsVC?.applyDarkChrome(dark)
        }
        updateWebNavUI()
        updateLangSegmentUI()
        updateDarkButtonUI()
        updateKeyButtonUI()
        updateCalcButtonUI()
        updateBoardLibraryButtonUI()
        updateStudyProgressUI(animated: false)
    }

    @objc private func toggleCalculatorButtonAction() {
        if settings.calculatorMode == .collapsed {
            setCalculatorMode(settings.lastOpenCalculatorMode)
        } else {
            setCalculatorMode(.collapsed)
        }
    }

    @objc func cycleCalculatorAction() {
        setCalculatorMode(settings.calculatorMode.next)
    }

    @objc func toggleCalculatorDockSideAction() {
        setCalculatorDockSide(settings.calculatorDockSide.toggled, animated: true)
    }

    func setCalculatorDockSide(_ side: CalculatorDockSide, animated: Bool = true) {
        guard settings.calculatorDockSide != side else { return }
        settings.calculatorDockSide = side
        applyCalculatorDockAndModeLayout(animated: animated)
    }

    func setCalculatorMode(_ mode: CalculatorDisplayMode) {
        if settings.calculatorMode == .scientific, !calculatorIslandView.isHidden {
            let h = calcHeightConstraint.constant
            if h >= 240 { settings.scientificCalcHeight = Double(h) }
        }
        let wasHidden = calculatorIslandView.isHidden
        settings.calculatorMode = mode
        applyCalculatorDockAndModeLayout(animated: true)
        updateCalcButtonUI()
        if mode != .collapsed && wasHidden && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animateIslandContentAppear(calcHostVC.view)
        }
    }

    private func applyCalculatorDockAndModeLayout(animated: Bool) {
        guard calculatorIslandView != nil,
              rightReferenceIslandView != nil,
              aiAssistantIslandView != nil else { return }
        let doLayout = {
            let mode = self.settings.calculatorMode
            let side = self.settings.calculatorDockSide
            let calcVisible = (mode != .collapsed)
            let refVisible = self.hasRightPinnedTab && !self.rightReferenceIslandView.isHidden
            let aiVisible = self.settings.isAIAssistantOpen && !self.aiAssistantIslandView.isHidden

            self.calculatorIslandView.isHidden = !calcVisible
            self.calculatorIslandView.resizeEdge = (side == .left) ? .right : .left
            self.calculatorIslandView.setVerticalResizeEnabled(mode == .scientific)

            // 1. Deactivate ALL mutually-exclusive anchor constraints FIRST so zero transient Auto Layout conflicts occur!
            NSLayoutConstraint.deactivate([
                self.calcLeadingConstraint,
                self.calcTrailingConstraint,
                self.academyBottomToCalcConstraint,
                self.academyBottomToRootConstraint,
                self.refBottomToCalcConstraint,
                self.refBottomToAIConstraint,
                self.refBottomToRootConstraint,
                self.aiTopConstraint,
                self.aiHeightConstraint,
                self.aiBottomToCalcConstraint,
                self.aiBottomToRootConstraint
            ])

            // 2. Activate exact clean combination for Left MathAcademy, Right Reference, Right AI, and Calculator!
            if side == .left {
                self.calcLeadingConstraint.isActive = true
            } else {
                self.calcTrailingConstraint.isActive = true
            }

            // Left MathAcademy bottom
            if calcVisible && side == .left {
                self.academyBottomToCalcConstraint.isActive = true
            } else {
                self.academyBottomToRootConstraint.isActive = true
            }

            // Right column: Reference Only | AI Only | Reference + AI Vertical Split | (Ref or AI) + Calculator
            if refVisible && aiVisible {
                // Vertical Split: Reference Tab on TOP, AI Assistant on BOTTOM with draggable top resize edge!
                self.refBottomToAIConstraint.isActive = true
                self.aiHeightConstraint.isActive = true
                self.aiBottomToRootConstraint.isActive = true
                self.aiAssistantIslandView.setVerticalResizeEnabled(true)
            } else if aiVisible {
                // AI Assistant occupies full right height (or sits above right-docked Calculator)
                self.refBottomToRootConstraint.isActive = true
                self.aiTopConstraint.isActive = true
                if calcVisible && side == .right {
                    self.aiBottomToCalcConstraint.isActive = true
                } else {
                    self.aiBottomToRootConstraint.isActive = true
                }
                self.aiAssistantIslandView.setVerticalResizeEnabled(false)
            } else {
                // Reference Tab only (full right height or above right-docked Calculator)
                if calcVisible && side == .right {
                    self.refBottomToCalcConstraint.isActive = true
                } else {
                    self.refBottomToRootConstraint.isActive = true
                }
                self.aiTopConstraint.isActive = true
                self.aiBottomToRootConstraint.isActive = true
                self.aiAssistantIslandView.setVerticalResizeEnabled(false)
            }

            switch mode {
            case .collapsed:
                break
            case .compact:
                self.calcHeightConstraint.constant = 88
            case .scientific:
                let desired = max(250, min(420, CGFloat(self.settings.scientificCalcHeight)))
                self.calcHeightConstraint.constant = desired
            }

            self.clampIslandsAndSyncCanvas()
        }

        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                doLayout()
                self.rootView.layoutSubtreeIfNeeded()
            }
        } else {
            doLayout()
        }
    }

    @objc func snipToBoardAction() {
        let target = boardVC.captureSnipTarget()
        guard let sourceTab = targetWebTab() else { return }
        sourceTab.beginSnip { [weak self] cgImage, logicalSize in
            self?.boardVC.insertSnippedImage(cgImage, logicalSize: logicalSize, into: target)
        }
    }

    @objc func toggleFormulasAction() {
        boardVC.toggleFormulaReferenceAction()
    }

    @objc func openBoardLibraryAction() {
        if let btn = boardLibraryButton {
            toggleBoardLibraryAction(btn)
        }
    }

    @objc private func toggleBoardLibraryAction(_ sender: NSButton) {
        if let existing = libraryPopover, existing.isShown {
            existing.close()
            libraryPopover = nil
            return
        }
        progressPopover?.close()
        progressPopover = nil
        boardVC.refreshEntriesList()

        let pop = NSPopover()
        pop.behavior = .transient
        let rootView = BoardLibraryPopoverView(
            entries: boardVC.entries,
            activeLessonID: boardVC.activeLessonEntry?.id,
            isViewingFormulas: boardVC.isViewingFormulas,
            folderURL: boardVC.store.rootURL,
            onSelectEntry: { [weak self] entry in
                self?.boardVC.openEntry(entry)
            },
            onCreateNewLesson: { [weak self] in
                guard let self else { return }
                _ = self.boardVC.createNewLesson(suggestedTitle: self.settings.currentLessonTitle)
            },
            onRenameEntry: { [weak self] entry, newTitle in
                self?.boardVC.renameEntry(entry, to: newTitle)
                self?.reopenLibraryPopoverIfShown()
            },
            onRevealInFinder: { [weak self] entry in
                self?.boardVC.revealEntryInFinder(entry)
            },
            onTrashEntry: { [weak self] entry in
                self?.boardVC.trashEntry(entry)
                self?.reopenLibraryPopoverIfShown()
            },
            onOpenFolderInFinder: { [weak self] in
                self?.boardVC.openLibraryFolderInFinder()
            },
            onChooseFolder: { [weak self] in
                self?.libraryPopover?.close()
                self?.chooseBoardsFolderAction()
            },
            onClose: { [weak self] in
                self?.libraryPopover?.close()
                self?.libraryPopover = nil
            }
        )
        let host = NSHostingController(rootView: rootView)
        pop.contentViewController = host
        let anchorRect = sender.convert(sender.bounds, to: self.rootView)
        pop.show(relativeTo: anchorRect, of: self.rootView, preferredEdge: .minY)
        libraryPopover = pop
    }

    private func reopenLibraryPopoverIfShown() {
        guard let pop = libraryPopover, pop.isShown, let btn = boardLibraryButton else { return }
        pop.close()
        libraryPopover = nil
        toggleBoardLibraryAction(btn)
    }

    @objc func chooseBoardsFolderAction() {
        let panel = NSOpenPanel()
        panel.title = "Выберите папку для хранения досок"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = boardVC.store.rootURL
        if panel.runModal() == .OK, let url = panel.url {
            _ = boardVC.switchBoardsFolder(to: url)
        }
    }

    @objc func openBoardsFolderInFinderAction() {
        boardVC.openLibraryFolderInFinder()
    }

    func openExternalBoardURL(_ url: URL) {
        boardVC.openExternalBoardURL(url)
    }

    @objc func newBoardAction() {
        _ = boardVC.createNewLesson(suggestedTitle: settings.currentLessonTitle)
    }

    // Tab Actions
    @objc func newTabAction() {
        academyTabsVC.openNewTab(url: URL(string: "https://mathacademy.com/learn")!, select: true)
    }

    @objc func closeTabAction() {
        if let pinned = pinnedReferenceVC.pinnedTab,
           targetWebTab()?.tabID == pinned.tabID {
            closeRightPinnedTab()
            return
        }
        academyTabsVC.closeActiveTab()
    }

    @objc func reloadActiveTabAction() {
        targetWebTab()?.reloadPage()
    }

    @objc func zoomWebInAction() {
        if window?.firstResponder === boardVC.activeCanvasView {
            boardVC.activeCanvasView.zoomBy(factor: 1.25)
            return
        }
        let next = min(1.6, ((settings.webPageZoom + 0.1) * 10).rounded() / 10)
        settings.webPageZoom = next
        academyTabsVC.applyZoom(next)
        pinnedReferenceVC.pinnedTab?.setZoom(next)
    }

    @objc func zoomWebOutAction() {
        if window?.firstResponder === boardVC.activeCanvasView {
            boardVC.activeCanvasView.zoomBy(factor: 0.8)
            return
        }
        let next = max(0.6, ((settings.webPageZoom - 0.1) * 10).rounded() / 10)
        settings.webPageZoom = next
        academyTabsVC.applyZoom(next)
        pinnedReferenceVC.pinnedTab?.setZoom(next)
    }

    @objc func zoomWebResetAction() {
        if window?.firstResponder === boardVC.activeCanvasView {
            boardVC.activeCanvasView.resetZoomAndCenter()
            return
        }
        settings.webPageZoom = 1.0
        academyTabsVC.applyZoom(1.0)
        pinnedReferenceVC.pinnedTab?.setZoom(1.0)
    }

    // Fallback Undo/Redo when window itself (not a text field/WebView) is first responder
    @objc func undo(_ sender: Any?) {
        boardVC.activeCanvasView.performUndo()
    }

    @objc func redo(_ sender: Any?) {
        boardVC.activeCanvasView.performRedo()
    }

    @objc func focusLessonAction() {
        academyTabsVC.focusActiveWebView()
    }

    @objc func focusCalculatorAction() {
        if settings.calculatorMode == .collapsed {
            setCalculatorMode(settings.lastOpenCalculatorMode)
        }
        calcVM.focusTrigger += 1
    }

    @objc func focusBoardAction() {
        boardVC.focusCanvas()
    }

    @objc func openSettingsSheet() {
        guard let parentWindow = window else { return }
        if let existing = settingsSheetWindow {
            parentWindow.beginSheet(existing)
            return
        }
        settings.cachedTranslationsCount = cache.count()
        let view = SettingsSheetView(
            settings: settings,
            onClearCache: { [weak self] in
                guard let self else { return }
                self.cache.clearAll()
                self.settings.cachedTranslationsCount = 0
                self.academyTabsVC.clearMemoryCacheAndRetranslate()
                self.pinnedReferenceVC.pinnedTab?.clearMemoryCacheAndRetranslate()
            },
            onKeyUpdated: { [weak self] in
                guard let self else { return }
                self.updateKeyButtonUI()
                self.updateLangSegmentUI()
                if self.settings.isTranslationEnabled {
                    self.academyTabsVC.retryTranslation()
                    self.pinnedReferenceVC.pinnedTab?.retryTranslation()
                }
            },
            onChooseFolder: { [weak self] in
                self?.chooseBoardsFolderAction()
            },
            onOpenFolderInFinder: { [weak self] in
                self?.openBoardsFolderInFinderAction()
            },
            onClose: { [weak self] in
                guard let self, let sheet = self.settingsSheetWindow else { return }
                parentWindow.endSheet(sheet)
                self.settingsSheetWindow = nil
            }
        )
        let host = NSHostingController(rootView: view)
        let sheet = NSWindow(contentViewController: host)
        sheet.styleMask = [.titled, .closable]
        sheet.appearance = parentWindow.appearance
        self.settingsSheetWindow = sheet
        parentWindow.beginSheet(sheet)
    }

    // MARK: - Window Lifecycle & Strict Save Verification

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmAndFlushBeforeExit()
    }

    func windowWillClose(_ notification: Notification) {
        boardVC.flushAllDirtySessions()
    }

    func confirmAndFlushBeforeExit() -> Bool {
        do {
            try boardVC.flushAllDirtySessionsStrict()
            return true
        } catch {
            if NSClassFromString("XCTestCase") != nil {
                return false
            }
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Не удалось сохранить изменения доски"
            alert.informativeText = "\(error.localizedDescription)\n\nОстаться в приложении, чтобы повторить сохранение?"
            alert.addButton(withTitle: "Остаться")
            alert.addButton(withTitle: "Закрыть без сохранения")
            return alert.runModal() == .alertSecondButtonReturn
        }
    }
}
