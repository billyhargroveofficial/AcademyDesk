import AcademyDeskCore
import AppKit
import SwiftUI

enum FormulaPresentation: Equatable {
    case collapsed
    case peek
    case editing
}

struct SnipTarget: Sendable {
    let boardID: UUID
    let boardURL: URL
    let isFormulas: Bool
}

/// Invisible top drag strip placed ABOVE the canvases and BELOW ALL floating Liquid Glass chrome,
/// so dragging empty top space moves the window (and double-click zooms) while NEVER stealing clicks from `∑`, `100% ▾`, or `Готово`!
@MainActor
private final class CanvasTopDragStripView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.zoom(nil)
            return
        }
        window?.performDrag(with: event)
    }
}

/// Exact `34×34` circular button for the Liquid Glass Tool Dock so macOS 27 `NSGlassEffectView`
/// can NEVER stretch the selection circle into a vertical oval — with subtle native hover/press micro-feedback!
@MainActor
private final class DockCircleButton: NSButton {
    let highlightCircle = PassThroughView()
    private let hoverCircle = PassThroughView()
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered: Bool = false
    private var isPressedDown: Bool = false

    override var intrinsicContentSize: NSSize { NSSize(width: 34, height: 34) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)

        hoverCircle.wantsLayer = true
        hoverCircle.layer?.cornerRadius = 17
        hoverCircle.layer?.cornerCurve = .circular
        hoverCircle.layer?.backgroundColor = NSColor.clear.cgColor
        hoverCircle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hoverCircle, positioned: .below, relativeTo: nil)

        highlightCircle.wantsLayer = true
        highlightCircle.layer?.cornerRadius = 17
        highlightCircle.layer?.cornerCurve = .circular
        highlightCircle.layer?.backgroundColor = NSColor.clear.cgColor
        highlightCircle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlightCircle, positioned: .below, relativeTo: nil)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 34),
            heightAnchor.constraint(equalToConstant: 34),
            hoverCircle.widthAnchor.constraint(equalToConstant: 34),
            hoverCircle.heightAnchor.constraint(equalToConstant: 34),
            hoverCircle.centerXAnchor.constraint(equalTo: centerXAnchor),
            hoverCircle.centerYAnchor.constraint(equalTo: centerYAnchor),
            highlightCircle.widthAnchor.constraint(equalToConstant: 34),
            highlightCircle.heightAnchor.constraint(equalToConstant: 34),
            highlightCircle.centerXAnchor.constraint(equalTo: centerXAnchor),
            highlightCircle.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard isEnabled else { return }
        isHovered = true
        updateHoverVisual()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        isPressedDown = false
        updateHoverVisual()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        isPressedDown = flag && isEnabled
        updateHoverVisual()
    }

    private func updateHoverVisual() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let target: CGColor
        if !isEnabled {
            target = NSColor.clear.cgColor
        } else if isPressedDown {
            target = (isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.11)).cgColor
        } else if isHovered {
            target = (isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.06)).cgColor
        } else {
            target = NSColor.clear.cgColor
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            hoverCircle.layer?.backgroundColor = target
        } else {
            CATransaction.begin()
            CATransaction.setAnimationDuration(isPressedDown ? 0.06 : 0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            hoverCircle.layer?.backgroundColor = target
            CATransaction.commit()
        }
    }
}

/// Right-hand / full-window infinite canvas workspace hosting:
/// 1. `lessonCanvasView` — the active daily lesson board (`.board` package in user's folder).
/// 2. `formulasCanvasView` — ONE live Formula Reference sheet (`Формулы.board`) reparented between:
///    - `.collapsed`: compact top-right Liquid Glass `∑` icon beside `100% ▾`.
///    - `.peek`: floating Liquid Glass translucent overlay with feathered blurred edges above the lesson canvas (read-only pan & zoom!).
///    - `.editing`: full-pane editable canvas with `Формулы · Редактирование · [Готово]` banner & bottom Tool Dock.
@MainActor
final class CanvasWorkspaceViewController: NSViewController {
    private let settings: AppSettings
    private(set) var store: BoardLibraryStore!

    private(set) var entries: [BoardEntry] = []
    private(set) var activeLessonEntry: BoardEntry?
    private(set) var formulaEntry: BoardEntry?
    private(set) var formulaPresentation: FormulaPresentation = .collapsed

    private(set) var lessonCanvasView: InfiniteCanvasView!
    private(set) var formulasCanvasView: InfiniteCanvasView!
    private(set) var formulaPeekOverlay: FormulaPeekOverlayView!

    private var editCanvasHost: NSView!
    private var formulasCanvasConstraints: [NSLayoutConstraint] = []
    private var editBannerConstraints: [NSLayoutConstraint] = []

    var isEditingFormulas: Bool { formulaPresentation == .editing }
    var isPeekingFormulas: Bool { formulaPresentation == .peek }
    var isViewingFormulas: Bool { formulaPresentation == .editing }

    /// The currently editable canvas for Tool Dock, keyboard shortcuts, Undo/Redo fallback, and Snip targeting.
    var activeCanvasView: InfiniteCanvasView {
        isEditingFormulas ? formulasCanvasView : lessonCanvasView
    }

    var activeVisibleEntry: BoardEntry? {
        isEditingFormulas ? formulaEntry : activeLessonEntry
    }

    // Floating chrome
    private(set) var dockContainerView: NSView!
    private var dockCenterXConstraint: NSLayoutConstraint?
    private(set) var topRightCanvasCapsule: NSView!
    private var topRightCapsuleTopConstraint: NSLayoutConstraint?
    private var topRightFormulaDivider: NSView!
    private(set) var formulasToggleButton: NSButton!
    private(set) var zoomMenuButton: NSButton!
    private(set) var formulasEditBanner: NSView!
    private(set) var editDoneButton: NSButton!

    // Dynamic layout obstructions from floating islands on BOTH sides
    private var topLeftObstruction: CGFloat = 0
    private var bottomLeftObstruction: CGFloat = 0
    private var bottomRightObstruction: CGFloat = 0
    private var peekMaxHeightLimit: CGFloat?
    private var topBarTopOffset: CGFloat = 6

    /// Legacy convenience setter (updates both topLeft and bottomLeft when used standalone in unit tests).
    var leftObstructionWidth: CGFloat {
        get { bottomLeftObstruction }
        set {
            updateCanvasObstructions(
                topLeft: newValue,
                bottomLeft: newValue,
                bottomRight: bottomRightObstruction,
                peekMaxHeight: peekMaxHeightLimit,
                topBarTop: topBarTopOffset
            )
        }
    }

    func updateCanvasObstructions(
        topLeft: CGFloat,
        bottomLeft: CGFloat,
        bottomRight: CGFloat,
        peekMaxHeight: CGFloat?,
        topBarTop: CGFloat
    ) {
        topLeftObstruction = max(0, topLeft)
        bottomLeftObstruction = max(0, bottomLeft)
        bottomRightObstruction = max(0, bottomRight)
        peekMaxHeightLimit = peekMaxHeight
        topBarTopOffset = topBarTop
        topRightCapsuleTopConstraint?.constant = topBarTop
        updateFreeAreaCentering()
        updatePeekLayoutSize()
    }

    // Responsive Peek geometry constraints
    private var peekWidthConstraint: NSLayoutConstraint!
    private var peekHeightConstraint: NSLayoutConstraint!
    private var preferredPeekSize: CGSize?
    private var resizeStartSize: CGSize = .zero

    private var toolButtons: [CanvasTool: DockCircleButton] = [:]
    private var penColorDot: PassThroughView!
    private(set) var undoBtn: NSButton!
    private(set) var redoBtn: NSButton!

    private(set) var activePopover: NSPopover?

    func dockButton(for tool: CanvasTool) -> NSButton? {
        toolButtons[tool]
    }
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var f18DownTime: TimeInterval = 0
    private var f18StartedTempPan: Bool = false
    private weak var responderBeforeEditing: NSResponder?
    private var presentationTransitionID: Int = 0

    // Per-session debounced saves bound to explicit entry URLs
    private var lessonSaveWork: DispatchWorkItem?
    private var formulasSaveWork: DispatchWorkItem?
    private var lessonDirty: Bool = false
    private var formulasDirty: Bool = false
    private var isLoadingBoard: Bool = false

    /// Test hooks to simulate save failures cleanly in `AppKitE2ETests`.
    var debugFailNextFormulaSave: Bool = false
    var debugFailNextLessonSave: Bool = false

    var onLibraryStateChanged: (() -> Void)?
    var onFormulaPresentationChanged: ((FormulaPresentation) -> Void)?
    var shouldIgnoreEscapeForSnip: (() -> Bool)?

    init(settings: AppSettings, customStore: BoardLibraryStore? = nil) {
        self.settings = settings
        if let customStore {
            self.store = customStore
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        if let obs = resignObserver { NotificationCenter.default.removeObserver(obs) }
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 800))
        root.wantsLayer = true
        self.view = root

        if store == nil {
            initializeStore(at: settings.boardsFolderURL, runMigration: !settings.isTestInstance)
        }

        buildCanvasLayers(in: root)
        // Top 44 pt drag strip placed ABOVE canvases and BELOW all floating Liquid Glass controls!
        let dragStrip = CanvasTopDragStripView()
        dragStrip.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(dragStrip)
        NSLayoutConstraint.activate([
            dragStrip.topAnchor.constraint(equalTo: root.topAnchor),
            dragStrip.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            dragStrip.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            dragStrip.heightAnchor.constraint(equalToConstant: 44)
        ])

        buildFloatingLiquidGlassDock(in: root)
        buildTopRightGlassControls(in: root)
        buildFormulaPeekOverlay(in: root)
        buildFormulasEditBanner(in: root)

        openInitialSessions()
        applyPresentation(.collapsed, animated: false)
        installKeyboardMonitor()
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let resignedID = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self,
                      let win = self.view.window,
                      resignedID == ObjectIdentifier(win) else { return }
                self.lessonCanvasView?.isSpacePanHeld = false
                self.lessonCanvasView?.isF18PanHeld = false
                self.formulasCanvasView?.isSpacePanHeld = false
                self.formulasCanvasView?.isF18PanHeld = false
            }
        }
        applyDarkMode(settings.isDarkMode)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateFreeAreaCentering()
        updatePeekLayoutSize()
    }

    private func updateFreeAreaCentering() {
        guard let dockCenterXConstraint else { return }
        let W = view.bounds.width
        guard W > 100 else { return }
        let dockW = max(287, dockContainerView.fittingSize.width)
        let leftEdge = bottomLeftObstruction
        let rightEdge = bottomRightObstruction
        let freeLeft = leftEdge
        let freeRight = max(freeLeft, W - rightEdge)
        var desiredCenterX = (freeLeft + freeRight) * 0.5
        // Clamp dock cleanly inside the window bounds with >= 12pt margin
        desiredCenterX = max(dockW * 0.5 + 12, min(W - dockW * 0.5 - 12, desiredCenterX))
        dockCenterXConstraint.constant = desiredCenterX - W * 0.5
    }

    private func initializeStore(at folderURL: URL, runMigration: Bool) {
        if let created = try? BoardLibraryStore(rootURL: folderURL) {
            self.store = created
        } else {
            let fallback = BoardLibraryStore.defaultRootURL()
            self.store = try! BoardLibraryStore(rootURL: fallback)
            settings.boardsFolderPath = fallback.path
        }
        if runMigration {
            let legacyDir = AppSettings.appSupportDirectory.appendingPathComponent("BoardsV2", isDirectory: true)
            let journal = AppSettings.appSupportDirectory.appendingPathComponent("migration-v2-journal.json")
            store.migrateLegacyBoardsIfNeeded(legacyDirectory: legacyDir, journalURL: journal)
        }
    }

    // MARK: - Canvas Layers (Lesson + Reparentable Formulas Canvas)

    private func buildCanvasLayers(in root: NSView) {
        lessonCanvasView = makeConfiguredCanvas(isFormulas: false)
        formulasCanvasView = makeConfiguredCanvas(isFormulas: true)
        formulasCanvasView.isCanvasActive = false

        editCanvasHost = NSView(frame: root.bounds)
        editCanvasHost.wantsLayer = true
        editCanvasHost.translatesAutoresizingMaskIntoConstraints = false
        editCanvasHost.isHidden = true

        root.addSubview(lessonCanvasView)
        root.addSubview(editCanvasHost)

        NSLayoutConstraint.activate([
            lessonCanvasView.topAnchor.constraint(equalTo: root.topAnchor),
            lessonCanvasView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            lessonCanvasView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            lessonCanvasView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            editCanvasHost.topAnchor.constraint(equalTo: root.topAnchor),
            editCanvasHost.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            editCanvasHost.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            editCanvasHost.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func makeConfiguredCanvas(isFormulas: Bool) -> InfiniteCanvasView {
        let cv = InfiniteCanvasView(frame: view.bounds)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.penWidth = settings.penWidth
        cv.inkColor = settings.inkColor
        cv.eraserKind = settings.eraserKind
        cv.isDarkMode = settings.isDarkMode

        cv.onDocumentChanged = { [weak self] in
            guard let self else { return }
            self.scheduleSave(isFormulas: isFormulas)
            if isFormulas {
                self.updatePeekEmptyHint()
            }
            if self.isEditingFormulas == isFormulas {
                self.syncDockState()
            }
        }
        cv.onCameraChanged = { [weak self] cam in
            guard let self else { return }
            if isFormulas {
                self.formulaPeekOverlay?.updateZoomReadout(cam.zoom)
            }
            if self.isEditingFormulas == isFormulas {
                self.updateZoomReadout(cam.zoom)
            }
        }
        cv.onToolStateChanged = { [weak self] in
            guard let self, self.isEditingFormulas == isFormulas else { return }
            self.syncDockState()
        }
        cv.onSaveImageAsset = { [weak self] cgImage in
            guard let self else { return nil }
            let targetURL = isFormulas ? self.formulaEntry?.url : self.activeLessonEntry?.url
            guard let targetURL else { return nil }
            return try? self.store.savePNGAsset(cgImage, in: targetURL)
        }
        cv.onLoadImageAsset = { [weak self] filename in
            guard let self else { return nil }
            let targetURL = isFormulas ? self.formulaEntry?.url : self.activeLessonEntry?.url
            guard let targetURL else { return nil }
            return self.store.loadPNGAsset(filename, in: targetURL)
        }
        return cv
    }

    private func attachFormulasCanvas(to host: NSView) {
        NSLayoutConstraint.deactivate(formulasCanvasConstraints)
        formulasCanvasConstraints.removeAll()
        if formulasCanvasView.superview !== host {
            formulasCanvasView.removeFromSuperview()
            host.addSubview(formulasCanvasView)
        }
        formulasCanvasConstraints = [
            formulasCanvasView.topAnchor.constraint(equalTo: host.topAnchor),
            formulasCanvasView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            formulasCanvasView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            formulasCanvasView.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ]
        NSLayoutConstraint.activate(formulasCanvasConstraints)
    }

    // MARK: - Top-Right Unified Liquid Glass Capsule (`∑ | 100% ▾`, height = 36, cornerRadius = 18)

    private func buildTopRightGlassControls(in root: NSView) {
        let toggleBtn = NSButton(title: "", target: self, action: #selector(toggleFormulaReferenceAction))
        toggleBtn.isBordered = false
        toggleBtn.refusesFirstResponder = true
        toggleBtn.wantsLayer = true
        toggleBtn.layer?.cornerRadius = 13
        toggleBtn.layer?.cornerCurve = .circular
        toggleBtn.imagePosition = .imageOnly
        toggleBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toggleBtn.widthAnchor.constraint(equalToConstant: 26),
            toggleBtn.heightAnchor.constraint(equalToConstant: 26)
        ])
        formulasToggleButton = toggleBtn

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 14)
        ])
        topRightFormulaDivider = divider

        let zoomBtn = NSButton(title: "100% ▾", target: self, action: #selector(showZoomAndBoardMenu(_:)))
        zoomBtn.isBordered = false
        zoomBtn.refusesFirstResponder = true
        zoomBtn.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        zoomBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            zoomBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            zoomBtn.heightAnchor.constraint(equalToConstant: 26)
        ])
        zoomMenuButton = zoomBtn

        let stack = NSStackView(views: [toggleBtn, divider, zoomBtn])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let capsuleView = GlassChromeFactory.makeCapsule(
            containing: stack,
            height: 30,
            verticalPad: 2,
            leadingPad: 5,
            trailingPad: 9,
            interactive: true
        )

        topRightCanvasCapsule = capsuleView
        root.addSubview(capsuleView)

        let topC = capsuleView.topAnchor.constraint(equalTo: root.topAnchor, constant: topBarTopOffset)
        topRightCapsuleTopConstraint = topC
        NSLayoutConstraint.activate([
            topC,
            capsuleView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            capsuleView.heightAnchor.constraint(equalToConstant: 30)
        ])

        updateFormulasToggleButtonUI()
    }

    private func updateFormulasToggleButtonUI() {
        guard let btn = formulasToggleButton else { return }
        let isPeek = (formulaPresentation == .peek)
        let isEdit = (formulaPresentation == .editing)
        btn.isHidden = isEdit
        topRightFormulaDivider?.isHidden = isEdit
        let tint: NSColor = isPeek
            ? .controlAccentColor
            : (settings.isDarkMode
                ? NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1)
                : NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: tint))
        btn.image = NSImage(systemSymbolName: "sum", accessibilityDescription: "Показать формулы")?.withSymbolConfiguration(cfg)
        btn.contentTintColor = tint
        btn.layer?.backgroundColor = isPeek
            ? NSColor.controlAccentColor.withAlphaComponent(settings.isDarkMode ? 0.24 : 0.16).cgColor
            : NSColor.clear.cgColor
        btn.toolTip = isPeek
            ? "Свернуть плавающие формулы (⌘⇧F)"
            : "Показать плавающие формулы поверх урока (⌘⇧F)"
    }

    // MARK: - Floating Blurred-Edge Liquid Glass Formula Peek Overlay

    private func buildFormulaPeekOverlay(in root: NSView) {
        let overlay = FormulaPeekOverlayView(frame: NSRect(x: 320, y: 52, width: 420, height: 300))
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.isHidden = true

        overlay.onEditRequested = { [weak self] in
            self?.enterFormulaEditMode(animated: true)
        }
        overlay.onCloseRequested = { [weak self] in
            self?.collapseFormulaPeek(animated: true)
        }
        overlay.onZoomPresetSelected = { [weak self] pct in
            self?.formulasCanvasView.setZoomPercent(pct)
        }
        overlay.onZoomResetRequested = { [weak self] in
            self?.formulasCanvasView.resetZoomAndCenter()
        }
        overlay.onResizeDragBegan = { [weak self] in
            guard let self else { return }
            self.resizeStartSize = CGSize(
                width: self.peekWidthConstraint.constant,
                height: self.peekHeightConstraint.constant
            )
        }
        overlay.onResizeDragChanged = { [weak self] delta in
            guard let self else { return }
            let target = CGSize(
                width: self.resizeStartSize.width + delta.width,
                height: self.resizeStartSize.height + delta.height
            )
            self.preferredPeekSize = target
            self.updatePeekLayoutSize()
        }

        formulaPeekOverlay = overlay
        root.addSubview(overlay)

        peekWidthConstraint = overlay.widthAnchor.constraint(equalToConstant: 420)
        peekHeightConstraint = overlay.heightAnchor.constraint(equalToConstant: 300)

        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: topRightCanvasCapsule.bottomAnchor, constant: 10),
            overlay.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            peekWidthConstraint,
            peekHeightConstraint
        ])
    }

    private func updatePeekLayoutSize() {
        guard peekWidthConstraint != nil, peekHeightConstraint != nil else { return }
        let totalW = max(300, view.bounds.width)
        let freeW = max(240, totalW - topLeftObstruction)
        let H = max(260, view.bounds.height)

        let maxW = max(220, min(580, freeW - 28))
        let minW = min(240, maxW)
        let rawMaxH = max(144, min((0.56 * H).rounded(), H - 126))
        let maxH = peekMaxHeightLimit.map { max(144, min(rawMaxH, $0)) } ?? rawMaxH
        let minH = min(160, maxH)

        let desiredW: CGFloat
        let desiredH: CGFloat
        if let pref = preferredPeekSize {
            desiredW = pref.width
            desiredH = pref.height
        } else {
            desiredW = min(430, max(260, (0.62 * freeW).rounded()))
            desiredH = min(310, (0.72 * desiredW).rounded(), (0.44 * H).rounded())
        }

        peekWidthConstraint.constant = max(minW, min(maxW, desiredW.rounded()))
        peekHeightConstraint.constant = max(minH, min(maxH, desiredH.rounded()))
    }

    private func updatePeekEmptyHint() {
        let isEmpty = formulasCanvasView.document.strokes.isEmpty && formulasCanvasView.document.images.isEmpty
        formulaPeekOverlay?.setEmptyHintVisible(isEmpty)
    }

    // MARK: - Full Edit Mode Top Liquid Glass Banner (`Формулы · Редактирование · [Готово]`)

    private func buildFormulasEditBanner(in root: NSView) {
        let icon = NSImageView()
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?.withSymbolConfiguration(iconCfg)
        icon.contentTintColor = .controlAccentColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "Формулы · Редактирование")
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        let doneBtn = NSButton(title: " Готово", target: self, action: #selector(finishFormulaEditAction))
        doneBtn.isBordered = false
        doneBtn.wantsLayer = true
        doneBtn.layer?.cornerRadius = 12
        doneBtn.layer?.cornerCurve = .continuous
        let checkCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        doneBtn.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Сохранить и закрыть")?.withSymbolConfiguration(checkCfg)
        doneBtn.imagePosition = .imageLeading
        doneBtn.imageHugsTitle = true
        doneBtn.font = .systemFont(ofSize: 12, weight: .semibold)
        doneBtn.contentTintColor = .white
        doneBtn.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        doneBtn.toolTip = "Сохранить формулы и вернуться к уроку (Esc или ⌘⇧F)"
        doneBtn.translatesAutoresizingMaskIntoConstraints = false
        editDoneButton = doneBtn

        let stack = NSStackView(views: [icon, label, doneBtn])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.setCustomSpacing(10, after: label)
        stack.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            doneBtn.heightAnchor.constraint(equalToConstant: 24),
            doneBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 92)
        ])

        let bannerView = GlassChromeFactory.makeCapsule(
            containing: stack,
            height: 30,
            verticalPad: 3,
            leadingPad: 11,
            trailingPad: 4,
            interactive: true
        )

        bannerView.isHidden = true
        bannerView.alphaValue = 0
        formulasEditBanner = bannerView
    }

    private func setEditBannerAttached(_ attached: Bool) {
        if attached {
            if formulasEditBanner.superview !== view {
                view.addSubview(formulasEditBanner)
                // Anchor right next to `100% ▾` so Edit Banner NEVER overlaps Top-Left navigation pill even at 820 pt!
                editBannerConstraints = [
                    formulasEditBanner.centerYAnchor.constraint(equalTo: topRightCanvasCapsule.centerYAnchor),
                    formulasEditBanner.trailingAnchor.constraint(equalTo: topRightCanvasCapsule.leadingAnchor, constant: -8),
                    formulasEditBanner.heightAnchor.constraint(equalToConstant: 30)
                ]
                NSLayoutConstraint.activate(editBannerConstraints)
            }
            formulasEditBanner.isHidden = false
        } else {
            NSLayoutConstraint.deactivate(editBannerConstraints)
            editBannerConstraints.removeAll()
            formulasEditBanner.removeFromSuperview()
            formulasEditBanner.isHidden = true
            formulasEditBanner.alphaValue = 0
        }
    }

    // MARK: - Bottom-Center Native Liquid Glass Tool Dock (Exact Concentricity: 22 - 5 = 17pt)

    private func buildFloatingLiquidGlassDock(in root: NSView) {
        let penBtn = makeDockToolButton(.pen, symbol: "pencil.tip", tooltip: "Перо (1 или B) — повторный клик: толщина и цвет")
        penColorDot = PassThroughView()
        penColorDot.wantsLayer = true
        penColorDot.layer?.cornerRadius = 3.5
        penColorDot.layer?.borderWidth = 1.0
        penColorDot.translatesAutoresizingMaskIntoConstraints = false
        penBtn.addSubview(penColorDot)
        NSLayoutConstraint.activate([
            penColorDot.widthAnchor.constraint(equalToConstant: 7),
            penColorDot.heightAnchor.constraint(equalToConstant: 7),
            penColorDot.centerXAnchor.constraint(equalTo: penBtn.centerXAnchor, constant: 8),
            penColorDot.centerYAnchor.constraint(equalTo: penBtn.centerYAnchor, constant: 8)
        ])

        let markerBtn = makeDockToolButton(.highlighter, symbol: "highlighter", tooltip: "Маркер — повторный клик: цвет")
        let eraserBtn = makeDockToolButton(.eraser, symbol: "eraser", tooltip: "Ластик (2 или E) — повторный клик: целый / часть")
        let selectBtn = makeDockToolButton(.select, symbol: "lasso", tooltip: "Выделение / перемещение (3 или V)")
        let handBtn = makeDockToolButton(.hand, symbol: "hand.raised", tooltip: "Рука / панорама (4, Space, F18, средняя кнопка)")

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 18)
        ])

        undoBtn = makeDockActionButton(symbol: "arrow.uturn.backward", tooltip: "Отменить (⌘Z)", action: #selector(undoAction))
        redoBtn = makeDockActionButton(symbol: "arrow.uturn.forward", tooltip: "Повторить (⇧⌘Z)", action: #selector(redoAction))

        let stack = NSStackView(views: [penBtn, markerBtn, eraserBtn, selectBtn, handBtn, divider, undoBtn, redoBtn])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.setCustomSpacing(9, after: handBtn)
        stack.setCustomSpacing(9, after: divider)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Explicit 5 pt padded inner wrapper so NSGlassEffectView NEVER stretches the 34×34 circles!
        let dockInner = NSView()
        dockInner.translatesAutoresizingMaskIntoConstraints = false
        dockInner.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: dockInner.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: dockInner.bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: dockInner.leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: dockInner.trailingAnchor, constant: -5)
        ])

        let dockView: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.tintColor = nil
            glass.cornerRadius = 22
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = true
            }
            glass.contentView = dockInner
            glass.translatesAutoresizingMaskIntoConstraints = false
            dockView = glass
        } else {
            let fallback = NSView()
            fallback.wantsLayer = true
            fallback.layer?.cornerRadius = 22
            fallback.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
            fallback.translatesAutoresizingMaskIntoConstraints = false
            fallback.addSubview(dockInner)
            NSLayoutConstraint.activate([
                dockInner.topAnchor.constraint(equalTo: fallback.topAnchor),
                dockInner.bottomAnchor.constraint(equalTo: fallback.bottomAnchor),
                dockInner.leadingAnchor.constraint(equalTo: fallback.leadingAnchor),
                dockInner.trailingAnchor.constraint(equalTo: fallback.trailingAnchor)
            ])
            dockView = fallback
        }

        dockContainerView = dockView
        root.addSubview(dockView)

        let cx = dockView.centerXAnchor.constraint(equalTo: root.centerXAnchor)
        dockCenterXConstraint = cx
        NSLayoutConstraint.activate([
            cx,
            dockView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            dockView.heightAnchor.constraint(equalToConstant: 44)
        ])

        syncDockState()
    }

    private func makeDockToolButton(_ tool: CanvasTool, symbol: String, tooltip: String) -> DockCircleButton {
        let btn = DockCircleButton()
        let cfg = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.toolTip = tooltip
        btn.target = self
        btn.action = #selector(dockToolClicked(_:))
        btn.translatesAutoresizingMaskIntoConstraints = false
        toolButtons[tool] = btn
        return btn
    }

    private func makeDockActionButton(symbol: String, tooltip: String, action: Selector) -> DockCircleButton {
        let btn = DockCircleButton()
        let cfg = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .regular)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        return btn
    }

    // MARK: - 3-State Formula Presentation State Machine (Collapsed <-> Peek -> Editing -> Collapsed)

    @objc func toggleFormulaReferenceAction() {
        switch formulaPresentation {
        case .collapsed:
            openFormulaPeek(animated: true)
        case .peek:
            collapseFormulaPeek(animated: true)
        case .editing:
            finishFormulaEditAndCollapse(animated: true)
        }
    }

    func openFormulaPeek(animated: Bool = true) {
        ensureFormulaEntryLoaded()
        applyPresentation(.peek, animated: animated)
    }

    func collapseFormulaPeek(animated: Bool = true) {
        if formulaPresentation == .editing {
            _ = finishFormulaEditAndCollapse(animated: animated)
            return
        }
        applyPresentation(.collapsed, animated: animated)
    }

    func enterFormulaEditMode(animated: Bool = true) {
        ensureFormulaEntryLoaded()
        responderBeforeEditing = view.window?.firstResponder
        applyPresentation(.editing, animated: animated)
    }

    @objc private func finishFormulaEditAction() {
        _ = finishFormulaEditAndCollapse(animated: true)
    }

    @discardableResult
    func finishFormulaEditAndCollapse(animated: Bool = true) -> Bool {
        guard formulaPresentation == .editing else {
            applyPresentation(.collapsed, animated: animated)
            return true
        }
        formulasCanvasView.finishActiveGestureIfNeeded()
        formulasSaveWork?.cancel()
        do {
            try saveSessionStrict(isFormulas: true)
        } catch {
            presentErrorAlert(error)
            return false
        }
        applyPresentation(.collapsed, animated: animated)
        return true
    }

    /// Backwards-compatible convenience wrapper (e.g. from Board Library or shortcuts)
    func setFormulaPresentation(_ target: FormulaPresentation, animated: Bool = false) {
        switch target {
        case .collapsed:
            if formulaPresentation == .editing {
                _ = finishFormulaEditAndCollapse(animated: animated)
            } else {
                applyPresentation(.collapsed, animated: animated)
            }
        case .peek:
            openFormulaPeek(animated: animated)
        case .editing:
            enterFormulaEditMode(animated: animated)
        }
    }

    private func ensureFormulaEntryLoaded() {
        guard formulaEntry == nil else { return }
        if let created = try? store.ensureFormulaReference(defaultGrid: settings.gridStyle) {
            formulaEntry = created
            if let doc = try? store.openDocument(at: created.url) {
                isLoadingBoard = true
                formulasCanvasView.loadDocument(doc)
                isLoadingBoard = false
            }
            refreshEntriesList()
        }
    }

    private func applyPresentation(_ next: FormulaPresentation, animated: Bool) {
        let previous = formulaPresentation
        activePopover?.close()

        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // Finish gestures cleanly on outgoing canvas
        if previous == .editing && next != .editing {
            formulasCanvasView.finishActiveGestureIfNeeded()
        }
        if previous != .editing && next == .editing {
            lessonCanvasView.finishActiveGestureIfNeeded()
        }

        // Sync active brush settings when entering edit mode
        if next == .editing {
            formulasCanvasView.activeTool = lessonCanvasView.activeTool
            formulasCanvasView.penWidth = settings.penWidth
            formulasCanvasView.inkColor = settings.inkColor
            formulasCanvasView.eraserKind = settings.eraserKind
        } else if previous == .editing {
            lessonCanvasView.activeTool = formulasCanvasView.activeTool
            lessonCanvasView.penWidth = settings.penWidth
            lessonCanvasView.inkColor = settings.inkColor
            lessonCanvasView.eraserKind = settings.eraserKind
        }

        formulaPresentation = next
        presentationTransitionID += 1
        let txID = presentationTransitionID
        var deferPresentationCallback = false

        switch next {
        case .collapsed:
            formulasCanvasView.isCanvasActive = false
            formulasCanvasView.isReadOnlyPeek = true
            editCanvasHost.isHidden = true
            setEditBannerAttached(false)
            lessonCanvasView.isHidden = false
            lessonCanvasView.isCanvasActive = true
            lessonCanvasView.needsDisplay = true

            if shouldAnimate && !formulaPeekOverlay.isHidden {
                deferPresentationCallback = true
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    self.formulaPeekOverlay.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.presentationTransitionID == txID, self.formulaPresentation == .collapsed else { return }
                        self.formulaPeekOverlay.isHidden = true
                        self.onFormulaPresentationChanged?(.collapsed)
                    }
                })
            } else {
                formulaPeekOverlay.isHidden = true
                formulaPeekOverlay.alphaValue = 0
            }

            // Restore responder after exiting Edit mode
            if previous == .editing {
                if let prev = responderBeforeEditing,
                   let prevView = prev as? NSView,
                   prevView.window === view.window,
                   !prevView.isHiddenOrHasHiddenAncestor {
                    view.window?.makeFirstResponder(prev)
                } else {
                    view.window?.makeFirstResponder(lessonCanvasView)
                }
                responderBeforeEditing = nil
            }

        case .peek:
            // Keep lesson canvas LIVE, visible, and active underneath!
            editCanvasHost.isHidden = true
            setEditBannerAttached(false)
            lessonCanvasView.isHidden = false
            lessonCanvasView.isCanvasActive = true

            // Reparent single live formulasCanvasView into floating Peek glass overlay (read-only pan/zoom!)
            attachFormulasCanvas(to: formulaPeekOverlay.canvasHostView)
            formulasCanvasView.isReadOnlyPeek = true
            formulasCanvasView.isHidden = false
            formulasCanvasView.isCanvasActive = true
            formulasCanvasView.needsDisplay = true
            formulaPeekOverlay.updateZoomReadout(formulasCanvasView.document.camera.zoom)
            updatePeekEmptyHint()
            updatePeekLayoutSize()

            // Immediately yield right slot BEFORE showing Peek so two Liquid Glass surfaces NEVER overlap!
            onFormulaPresentationChanged?(.peek)
            deferPresentationCallback = true

            formulaPeekOverlay.isHidden = false
            if shouldAnimate {
                formulaPeekOverlay.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.20
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    self.formulaPeekOverlay.animator().alphaValue = 1
                }
            } else {
                formulaPeekOverlay.alphaValue = 1
            }

        case .editing:
            // Full-pane editable Formulas canvas!
            formulaPeekOverlay.isHidden = true
            formulaPeekOverlay.alphaValue = 0
            lessonCanvasView.isCanvasActive = false
            lessonCanvasView.isHidden = true

            attachFormulasCanvas(to: editCanvasHost)
            formulasCanvasView.isReadOnlyPeek = false
            formulasCanvasView.isHidden = false
            formulasCanvasView.isCanvasActive = true
            formulasCanvasView.needsDisplay = true
            editCanvasHost.isHidden = false
            setEditBannerAttached(true)
            formulasEditBanner.alphaValue = 1

            if shouldAnimate {
                editCanvasHost.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.20
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    self.editCanvasHost.animator().alphaValue = 1
                }
            } else {
                editCanvasHost.alphaValue = 1
            }

            view.window?.makeFirstResponder(formulasCanvasView)
        }

        updateFormulasToggleButtonUI()
        updateZoomReadout(activeCanvasView.document.camera.zoom)
        syncDockState()
        onLibraryStateChanged?()
        if !deferPresentationCallback {
            onFormulaPresentationChanged?(formulaPresentation)
        }
    }

    // MARK: - Board Library Operations

    func refreshEntriesList() {
        entries = (try? store.listEntries()) ?? []
        if let formula = formulaEntry,
           let refreshed = entries.first(where: { $0.url.standardizedFileURL == formula.url.standardizedFileURL }) {
            formulaEntry = refreshed
        } else if formulaEntry == nil, let formula = entries.first(where: \.isFormulaReference) {
            formulaEntry = formula
        }
        if let active = activeLessonEntry,
           let refreshed = entries.first(where: { $0.url.standardizedFileURL == active.url.standardizedFileURL }) {
            activeLessonEntry = refreshed
        }
        onLibraryStateChanged?()
    }

    private func openInitialSessions() {
        isLoadingBoard = true
        defer { isLoadingBoard = false }

        // 1. Load pinned Formula Reference — decode BEFORE binding URL so corrupt files are NEVER overwritten!
        if let formula = try? store.ensureFormulaReference(defaultGrid: settings.gridStyle) {
            do {
                let doc = try store.openDocument(at: formula.url)
                formulaEntry = formula
                formulasCanvasView.loadDocument(doc)
                formulasDirty = false
            } catch {
                formulaEntry = nil
                presentErrorAlert(error)
            }
        }

        // 2. Load last active lesson or create a fresh one — decode BEFORE binding URL!
        entries = (try? store.listEntries()) ?? []
        let lessons = entries.filter { !$0.isFormulaReference }
        let savedID = settings.activeLessonID

        let targetLesson: BoardEntry?
        if let savedID, let match = lessons.first(where: { $0.id == savedID }) {
            targetLesson = match
        } else if let latest = lessons.first {
            targetLesson = latest
        } else {
            targetLesson = try? store.createLesson(title: "Черновик", grid: settings.gridStyle)
        }

        if let targetLesson {
            do {
                let doc = try store.openDocument(at: targetLesson.url)
                activeLessonEntry = targetLesson
                settings.activeLessonID = targetLesson.id
                lessonCanvasView.loadDocument(doc)
                lessonDirty = false
            } catch {
                activeLessonEntry = nil
                presentErrorAlert(error)
            }
        }

        refreshEntriesList()
        updateFormulasToggleButtonUI()
        updatePeekEmptyHint()
        updateZoomReadout(activeCanvasView.document.camera.zoom)
        syncDockState()
    }

    func openEntry(_ entry: BoardEntry) {
        if entry.isFormulaReference {
            if formulaEntry?.url.standardizedFileURL != entry.url.standardizedFileURL {
                do {
                    try flushAllDirtySessionsStrict()
                    let doc = try store.openDocument(at: entry.url)
                    formulaEntry = entry
                    isLoadingBoard = true
                    formulasCanvasView.loadDocument(doc)
                    formulasDirty = false
                    isLoadingBoard = false
                } catch {
                    presentErrorAlert(error)
                    return
                }
            }
            if formulaPresentation != .editing {
                openFormulaPeek(animated: true)
            }
            return
        }

        if formulaPresentation == .editing {
            guard finishFormulaEditAndCollapse(animated: false) else { return }
        }

        if activeLessonEntry?.url.standardizedFileURL == entry.url.standardizedFileURL {
            if formulaPresentation != .collapsed {
                applyPresentation(.collapsed, animated: true)
            }
            focusCanvas()
            return
        }

        do {
            try flushAllDirtySessionsStrict()
            let doc = try store.openDocument(at: entry.url)
            isLoadingBoard = true
            activeLessonEntry = entry
            settings.activeLessonID = entry.id
            lessonCanvasView.loadDocument(doc)
            lessonDirty = false
            isLoadingBoard = false
            applyPresentation(.collapsed, animated: false)
            focusCanvas()
            updateZoomReadout(lessonCanvasView.document.camera.zoom)
            syncDockState()
            onLibraryStateChanged?()
        } catch {
            presentErrorAlert(error)
        }
    }

    func openExternalBoardURL(_ url: URL) {
        guard url.pathExtension.lowercased() == "board" else { return }
        // Validate document BEFORE switching the user's persistent boards folder!
        let parent = url.deletingLastPathComponent()
        guard let tempStore = try? BoardLibraryStore(rootURL: parent),
              (try? tempStore.openDocument(at: url)) != nil else {
            presentErrorAlert(BoardLibraryError.corruptDocument(url, "Не удалось открыть пакет доски"))
            return
        }
        if parent.standardizedFileURL != store.rootURL.standardizedFileURL {
            guard switchBoardsFolder(to: parent) else { return }
        }
        refreshEntriesList()
        if let entry = store.entry(at: url) {
            openEntry(entry)
        }
    }

    @discardableResult
    func createNewLesson(suggestedTitle: String? = nil) -> BoardEntry? {
        if formulaPresentation == .editing {
            guard finishFormulaEditAndCollapse(animated: false) else { return nil }
        }
        do {
            try flushAllDirtySessionsStrict()
            let title = (suggestedTitle?.isEmpty == false ? suggestedTitle! : settings.currentLessonTitle)
            let created = try store.createLesson(title: title, day: Date(), grid: settings.gridStyle)
            let doc = try store.openDocument(at: created.url)
            isLoadingBoard = true
            activeLessonEntry = created
            settings.activeLessonID = created.id
            lessonCanvasView.loadDocument(doc)
            lessonDirty = false
            isLoadingBoard = false
            refreshEntriesList()
            applyPresentation(.collapsed, animated: false)
            focusCanvas()
            updateZoomReadout(lessonCanvasView.document.camera.zoom)
            syncDockState()
            return created
        } catch {
            presentErrorAlert(error)
            return nil
        }
    }

    func renameEntry(_ entry: BoardEntry, to newTitle: String) {
        do {
            try flushAllDirtySessionsStrict()
            let updated = try store.rename(entry, to: newTitle)
            if entry.isFormulaReference {
                formulaEntry = updated
            } else if activeLessonEntry?.url.standardizedFileURL == entry.url.standardizedFileURL {
                activeLessonEntry = updated
            }
            refreshEntriesList()
            updateFormulasToggleButtonUI()
        } catch {
            presentErrorAlert(error)
        }
    }

    func trashEntry(_ entry: BoardEntry) {
        guard !entry.isFormulaReference else { return }
        do {
            try flushAllDirtySessionsStrict()
            try store.trash(entry)
            refreshEntriesList()
            if activeLessonEntry?.url.standardizedFileURL == entry.url.standardizedFileURL {
                activeLessonEntry = nil
                lessonDirty = false
                let remaining = entries.filter { !$0.isFormulaReference }
                if let next = remaining.first {
                    openEntry(next)
                } else {
                    createNewLesson(suggestedTitle: "Черновик")
                }
            }
        } catch {
            presentErrorAlert(error)
        }
    }

    func revealEntryInFinder(_ entry: BoardEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
    }

    func openLibraryFolderInFinder() {
        NSWorkspace.shared.open(store.rootURL)
    }

    @discardableResult
    func switchBoardsFolder(to newFolderURL: URL) -> Bool {
        if formulaPresentation == .editing {
            guard finishFormulaEditAndCollapse(animated: false) else { return false }
        }
        do {
            try flushAllDirtySessionsStrict()
        } catch {
            presentErrorAlert(error)
            return false
        }
        settings.boardsFolderPath = newFolderURL.path
        initializeStore(at: newFolderURL, runMigration: false)
        activeLessonEntry = nil
        formulaEntry = nil
        lessonDirty = false
        formulasDirty = false
        openInitialSessions()
        applyPresentation(.collapsed, animated: false)
        return true
    }

    // MARK: - Snip Target Binding (Lands Centered in Free Canvas Zone of Exact Target Board!)

    func captureSnipTarget() -> SnipTarget? {
        guard let entry = activeVisibleEntry else { return nil }
        return SnipTarget(boardID: entry.id, boardURL: entry.url, isFormulas: isEditingFormulas)
    }

    private func unobstructedCanvasCenter() -> CGPoint? {
        let W = view.bounds.width
        let H = view.bounds.height
        guard W > 100, H > 100 else { return nil }
        let left = max(topLeftObstruction, bottomLeftObstruction)
        let right = bottomRightObstruction
        let freeLeft = min(left, W - 200)
        let freeRight = max(freeLeft + 100, W - right)
        return CGPoint(x: (freeLeft + freeRight) * 0.5, y: H * 0.5)
    }

    func insertSnippedImage(_ cgImage: CGImage, logicalSize: CGSize, into target: SnipTarget?) {
        let screenCenter = unobstructedCanvasCenter()
        if let target {
            if target.isFormulas,
               formulaEntry?.id == target.boardID,
               formulaEntry?.url.standardizedFileURL == target.boardURL.standardizedFileURL {
                formulasCanvasView.insertImage(
                    cgImage,
                    logicalSize: logicalSize,
                    selectAfterInsert: formulaPresentation == .editing,
                    targetScreenCenter: screenCenter
                )
                if formulaPresentation == .editing {
                    formulasCanvasView.activeTool = .pen
                    syncDockState()
                }
                scheduleSave(isFormulas: true)
                try? saveSessionStrict(isFormulas: true)
                updatePeekEmptyHint()
                return
            }

            if !target.isFormulas,
               activeLessonEntry?.id == target.boardID,
               activeLessonEntry?.url.standardizedFileURL == target.boardURL.standardizedFileURL {
                lessonCanvasView.insertImage(
                    cgImage,
                    logicalSize: logicalSize,
                    selectAfterInsert: true,
                    targetScreenCenter: screenCenter
                )
                lessonCanvasView.activeTool = .pen
                scheduleSave(isFormulas: false)
                if !isEditingFormulas { syncDockState() }
                return
            }

            // Target board was switched away before snip callback completed: verify package STILL exists before writing PNG!
            do {
                var doc = try store.openDocument(at: target.boardURL)
                let filename = try store.savePNGAsset(cgImage, in: target.boardURL)
                let visible = doc.camera.visibleWorldRect(viewportSize: CGSize(width: 760, height: 640))
                let w = max(32.0, Double(logicalSize.width) / doc.camera.zoom)
                let h = max(32.0, Double(logicalSize.height) / doc.camera.zoom)
                let frame = CGRect(
                    x: Double(visible.midX) - w * 0.5,
                    y: Double(visible.midY) - h * 0.5,
                    width: w,
                    height: h
                )
                doc.images.append(ImageCard(assetFilename: filename, frame: frame))
                try store.saveDocument(doc, to: target.boardURL)
            } catch {
                presentErrorAlert(error)
            }
            return
        }

        // Fallback if no explicit target was captured
        activeCanvasView.insertImage(
            cgImage,
            logicalSize: logicalSize,
            selectAfterInsert: true,
            targetScreenCenter: screenCenter
        )
        activeCanvasView.activeTool = .pen
        scheduleSave(isFormulas: isEditingFormulas)
        syncDockState()
    }

    // MARK: - Dock Actions & Popovers

    @objc private func dockToolClicked(_ sender: NSButton) {
        guard let pair = toolButtons.first(where: { $0.value === sender }) else { return }
        let clicked = pair.key

        if activeCanvasView.activeTool == clicked {
            if clicked == .pen || clicked == .highlighter {
                showPenOptionsPopover(relativeTo: sender, isHighlighter: clicked == .highlighter)
            } else if clicked == .eraser {
                showEraserOptionsPopover(relativeTo: sender)
            }
            return
        }

        activePopover?.close()
        lessonCanvasView.activeTool = clicked
        formulasCanvasView.activeTool = clicked
        syncDockState()
    }

    private func showPenOptionsPopover(relativeTo view: NSView, isHighlighter: Bool) {
        activePopover?.close()
        let pop = NSPopover()
        pop.behavior = .transient
        let rootView = PenOptionsPopoverView(
            isHighlighter: isHighlighter,
            isDarkMode: settings.isDarkMode,
            selectedWidth: settings.penWidth,
            selectedColor: settings.inkColor,
            onSelectWidth: { [weak self] w in
                guard let self else { return }
                self.settings.penWidth = w
                self.lessonCanvasView.penWidth = w
                self.formulasCanvasView.penWidth = w
                self.syncDockState()
            },
            onSelectColor: { [weak self] chosen in
                guard let self else { return }
                self.settings.inkColor = chosen
                self.lessonCanvasView.inkColor = chosen
                self.formulasCanvasView.inkColor = chosen
                self.activePopover?.close()
                self.syncDockState()
            }
        )
        pop.contentViewController = NSHostingController(rootView: rootView)
        // Convert anchor out of NSGlassEffectView.contentView into self.view so NSPopover points pixel-exact!
        let anchorRect = view.convert(view.bounds, to: self.view)
        pop.show(relativeTo: anchorRect, of: self.view, preferredEdge: .maxY)
        activePopover = pop
    }

    private func showEraserOptionsPopover(relativeTo view: NSView) {
        activePopover?.close()
        let pop = NSPopover()
        pop.behavior = .transient
        let rootView = EraserOptionsPopoverView(
            selectedKind: settings.eraserKind,
            onSelectKind: { [weak self] chosen in
                guard let self else { return }
                self.settings.eraserKind = chosen
                self.lessonCanvasView.eraserKind = chosen
                self.formulasCanvasView.eraserKind = chosen
                self.activePopover?.close()
                self.syncDockState()
            }
        )
        pop.contentViewController = NSHostingController(rootView: rootView)
        // Convert anchor out of NSGlassEffectView.contentView into self.view so NSPopover points pixel-exact!
        let anchorRect = view.convert(view.bounds, to: self.view)
        pop.show(relativeTo: anchorRect, of: self.view, preferredEdge: .maxY)
        activePopover = pop
    }

    @objc private func undoAction() {
        activeCanvasView.performUndo()
    }

    @objc private func redoAction() {
        activeCanvasView.performRedo()
    }

    @objc private func showZoomAndBoardMenu(_ sender: NSButton) {
        let menu = NSMenu()
        let curPct = Int(round(activeCanvasView.document.camera.zoom * 100))
        for pct in [50, 75, 100, 125, 150, 200] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(zoomPresetSelected(_:)), keyEquivalent: "")
            item.tag = pct
            item.state = (abs(curPct - pct) <= 2) ? .on : .off
            item.target = self
            menu.addItem(item)
        }
        let resetItem = NSMenuItem(title: "100% и центрировать", action: #selector(resetZoomAction), keyEquivalent: "0")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        for (idx, style) in CanvasGridStyle.allCases.enumerated() {
            let item = NSMenuItem(title: "Фон: \(style.title)", action: #selector(gridStyleSelected(_:)), keyEquivalent: "")
            item.tag = idx
            item.state = (activeCanvasView.document.gridStyle == style) ? .on : .off
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let newItem = NSMenuItem(title: "Новый урок", action: #selector(newBoardMenuAction), keyEquivalent: "")
        newItem.target = self
        menu.addItem(newItem)

        let revealItem = NSMenuItem(title: "Показать файл в Finder", action: #selector(revealActiveInFinderAction), keyEquivalent: "")
        revealItem.target = self
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let clearTitle = isEditingFormulas ? "Очистить все формулы…" : "Очистить текущий лист…"
        let clearItem = NSMenuItem(title: clearTitle, action: #selector(clearBoardMenuAction), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 6), in: sender)
    }

    @objc private func zoomPresetSelected(_ sender: NSMenuItem) {
        activeCanvasView.setZoomPercent(Double(sender.tag))
    }

    @objc private func resetZoomAction() {
        activeCanvasView.resetZoomAndCenter()
    }

    @objc private func gridStyleSelected(_ sender: NSMenuItem) {
        let all = CanvasGridStyle.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let style = all[sender.tag]
        settings.gridStyle = style
        activeCanvasView.setGridStyle(style)
    }

    @objc private func newBoardMenuAction() {
        createNewLesson(suggestedTitle: settings.currentLessonTitle)
    }

    @objc private func revealActiveInFinderAction() {
        if let active = activeVisibleEntry {
            revealEntryInFinder(active)
        }
    }

    @objc private func clearBoardMenuAction() {
        let doc = activeCanvasView.document
        let alert = NSAlert()
        if isEditingFormulas {
            alert.alertStyle = .warning
            alert.messageText = "Очистить все формулы?"
            alert.informativeText = "На закреплённой доске «Формулы» сейчас \(doc.strokes.count) штрихов и \(doc.images.count) фрагментов. Действие можно отменить через ⌘Z."
            // Cancel is FIRST (default on Return/Esc) so Formulas can never be wiped accidentally!
            let cancelBtn = alert.addButton(withTitle: "Отмена")
            cancelBtn.keyEquivalent = "\r"
            alert.addButton(withTitle: "Очистить формулы")
            if alert.runModal() == .alertSecondButtonReturn {
                activeCanvasView.clearBoard()
            }
        } else {
            let title = activeLessonEntry?.title ?? "лист"
            alert.messageText = "Очистить «\(title)»?"
            alert.informativeText = "Штрихи и вставленные фрагменты можно будет вернуть через ⌘Z."
            alert.addButton(withTitle: "Очистить")
            alert.addButton(withTitle: "Отмена")
            if alert.runModal() == .alertFirstButtonReturn {
                activeCanvasView.clearBoard()
            }
        }
    }

    // MARK: - Sync Visual State

    private func syncDockState() {
        let cv = activeCanvasView
        let visualActive: CanvasTool = cv.isEffectivelyPanning ? .hand : cv.activeTool
        for (tool, btn) in toolButtons {
            let active = (tool == visualActive)
            btn.highlightCircle.layer?.backgroundColor = active
                ? NSColor.controlAccentColor.withAlphaComponent(settings.isDarkMode ? 0.28 : 0.18).cgColor
                : NSColor.clear.cgColor
            btn.contentTintColor = active ? .controlAccentColor : .labelColor
        }
        penColorDot?.layer?.backgroundColor = InkColorPalette.nsColor(settings.inkColor, dark: settings.isDarkMode).cgColor
        penColorDot?.layer?.borderColor = (settings.isDarkMode
            ? NSColor.black.withAlphaComponent(0.55)
            : NSColor.white.withAlphaComponent(0.85)).cgColor

        undoBtn?.isEnabled = cv.canUndoCanvas
        redoBtn?.isEnabled = cv.canRedoCanvas
        undoBtn?.alphaValue = cv.canUndoCanvas ? 1.0 : 0.35
        redoBtn?.alphaValue = cv.canRedoCanvas ? 1.0 : 0.35
    }

    private var lastZoomPercentDisplayed: Int?
    private var lastZoomDarkDisplayed: Bool?

    private func updateZoomReadout(_ zoom: Double) {
        let pct = Int(round(zoom * 100))
        if lastZoomPercentDisplayed == pct && lastZoomDarkDisplayed == settings.isDarkMode {
            return
        }
        lastZoomPercentDisplayed = pct
        lastZoomDarkDisplayed = settings.isDarkMode
        let text = "\(pct)% ▾"
        let fg = settings.isDarkMode
            ? NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1)
        zoomMenuButton?.attributedTitle = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: fg
            ]
        )
    }

    func applyDarkMode(_ dark: Bool) {
        settings.isDarkMode = dark
        lessonCanvasView?.isDarkMode = dark
        formulasCanvasView?.isDarkMode = dark
        formulaPeekOverlay?.applyDarkMode(dark)
        editDoneButton?.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        updateFormulasToggleButtonUI()
        updateZoomReadout(activeCanvasView.document.camera.zoom)
        syncDockState()
    }

    func focusCanvas() {
        view.window?.makeFirstResponder(activeCanvasView)
    }

    // MARK: - Keyboard Monitor (Esc, F18, Space, Ctrl+Opt+Cmd+1..4)

    private func isTextEditorFocused() -> Bool {
        guard let fr = view.window?.firstResponder else { return false }
        if fr === lessonCanvasView || fr === formulasCanvasView { return false }
        if fr is NSTextView || fr is NSTextField { return true }
        let name = String(describing: type(of: fr))
        return name.contains("WK") || name.contains("Text")
    }

    private func installKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, let win = self.view.window, event.window === win else { return event }
            return self.handleKeyEvent(event)
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection([.control, .option, .command, .shift])

        if event.type == .keyDown {
            // Escape: let active Snip cancel first, then close popover, then exit Formula Edit or collapse Formula Peek
            if event.keyCode == 53 && mods.isEmpty && !event.isARepeat {
                if shouldIgnoreEscapeForSnip?() == true {
                    return event
                }
                if let pop = activePopover, pop.isShown {
                    pop.close()
                    return nil
                }
                if formulaPresentation == .editing {
                    _ = finishFormulaEditAndCollapse(animated: true)
                    return nil
                }
                if formulaPresentation == .peek && !isTextEditorFocused() {
                    collapseFormulaPeek(animated: true)
                    return nil
                }
            }

            if event.keyCode == 79 && !event.isARepeat {
                f18DownTime = ProcessInfo.processInfo.systemUptime
                if activeCanvasView.activeTool != .hand {
                    activeCanvasView.isF18PanHeld = true
                    f18StartedTempPan = true
                } else {
                    f18StartedTempPan = false
                }
                return nil
            }

            if mods == [.control, .option, .command] {
                switch event.keyCode {
                case 18: setToolOnBoth(.pen); return nil
                case 19: setToolOnBoth(.eraser); return nil
                case 20: setToolOnBoth(.select); return nil
                case 21: setToolOnBoth(.hand); return nil
                default: break
                }
            }

            if event.keyCode == 49 && !isTextEditorFocused() {
                if !event.isARepeat {
                    activeCanvasView.isSpacePanHeld = true
                }
                return nil
            }
            return event
        }

        if event.type == .keyUp {
            if event.keyCode == 79 {
                let quick = (ProcessInfo.processInfo.systemUptime - f18DownTime) < 0.25
                activeCanvasView.isF18PanHeld = false
                if f18StartedTempPan && quick {
                    setToolOnBoth(.hand)
                } else if !f18StartedTempPan {
                    setToolOnBoth(.pen)
                }
                return nil
            }
            if event.keyCode == 49 && activeCanvasView.isSpacePanHeld {
                activeCanvasView.isSpacePanHeld = false
                return nil
            }
        }
        return event
    }

    private func setToolOnBoth(_ tool: CanvasTool) {
        lessonCanvasView.activeTool = tool
        formulasCanvasView.activeTool = tool
        syncDockState()
    }

    // MARK: - Bound Per-Session Saving (Zero-Stall Async Autosave + Explicit Strict Flush on Done/Close)

    private let autosaveQueue = DispatchQueue(label: "local.billy.academydesk.autosave", qos: .utility)
    private var lessonSaveRevision: UInt64 = 0
    private var formulasSaveRevision: UInt64 = 0

    private func scheduleSave(isFormulas: Bool) {
        guard !isLoadingBoard else { return }
        if isFormulas {
            formulasDirty = true
            formulasSaveRevision &+= 1
            let targetRev = formulasSaveRevision
            formulasSaveWork?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.dispatchAsyncAutosave(isFormulas: true, expectedRevision: targetRev)
            }
            formulasSaveWork = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
        } else {
            lessonDirty = true
            lessonSaveRevision &+= 1
            let targetRev = lessonSaveRevision
            lessonSaveWork?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.dispatchAsyncAutosave(isFormulas: false, expectedRevision: targetRev)
            }
            lessonSaveWork = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
        }
    }

    private func dispatchAsyncAutosave(isFormulas: Bool, expectedRevision: UInt64) {
        let canvas = isFormulas ? formulasCanvasView : lessonCanvasView
        // Never contend with an active in-progress stroke: politely defer 400ms!
        if canvas?.isActivelyInteracting == true {
            let item = DispatchWorkItem { [weak self] in
                self?.dispatchAsyncAutosave(isFormulas: isFormulas, expectedRevision: expectedRevision)
            }
            if isFormulas {
                formulasSaveWork = item
            } else {
                lessonSaveWork = item
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
            return
        }

        let isDirty = isFormulas ? formulasDirty : lessonDirty
        let currentRev = isFormulas ? formulasSaveRevision : lessonSaveRevision
        let entryURL = isFormulas ? formulaEntry?.url : activeLessonEntry?.url
        guard isDirty, currentRev == expectedRevision, let url = entryURL, let doc = canvas?.document else {
            return
        }
        // Keep simulated error hooks firing only on explicit strict saves
        if (isFormulas && debugFailNextFormulaSave) || (!isFormulas && debugFailNextLessonSave) {
            return
        }

        let storeRef = self.store!
        autosaveQueue.async { [weak self] in
            do {
                try storeRef.saveDocument(doc, to: url)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if isFormulas {
                        if self.formulasSaveRevision == expectedRevision && self.formulaEntry?.url == url {
                            self.formulasDirty = false
                        }
                    } else {
                        if self.lessonSaveRevision == expectedRevision && self.activeLessonEntry?.url == url {
                            self.lessonDirty = false
                        }
                    }
                }
            } catch {
                // Keep dirty flag set so next autosave or strict flush retries and reports error!
            }
        }
    }

    private func saveSessionStrict(isFormulas: Bool) throws {
        // Drain any in-flight background write first so files never race!
        autosaveQueue.sync {}
        if isFormulas {
            guard formulasDirty, let entry = formulaEntry else { return }
            if debugFailNextFormulaSave {
                debugFailNextFormulaSave = false
                throw NSError(
                    domain: "AcademyDesk.SaveError",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить «Формулы.board» (имитация ошибки записи)"]
                )
            }
            try store.saveDocument(formulasCanvasView.document, to: entry.url)
            formulasDirty = false
        } else {
            guard lessonDirty, let entry = activeLessonEntry else { return }
            if debugFailNextLessonSave {
                debugFailNextLessonSave = false
                throw NSError(
                    domain: "AcademyDesk.SaveError",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить «\(entry.title)» (имитация ошибки записи)"]
                )
            }
            try store.saveDocument(lessonCanvasView.document, to: entry.url)
            lessonDirty = false
        }
    }

    func flushAllDirtySessionsStrict() throws {
        lessonCanvasView?.finishActiveGestureIfNeeded()
        formulasCanvasView?.finishActiveGestureIfNeeded()
        lessonSaveWork?.cancel()
        formulasSaveWork?.cancel()
        try saveSessionStrict(isFormulas: false)
        try saveSessionStrict(isFormulas: true)
    }

    func flushAllDirtySessions() {
        try? flushAllDirtySessionsStrict()
    }

    private func presentErrorAlert(_ error: Error) {
        // Never block headless xctest runs with a modal NSAlert!
        if NSClassFromString("XCTestCase") != nil {
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Ошибка работы с доской"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "ОК")
        alert.runModal()
    }
}
