import AcademyDeskCore
import AppKit
import simd

public enum CanvasTool: String, Equatable, Sendable {
    case pen
    case highlighter
    case eraser
    case select
    case hand
}

@MainActor
final class InfiniteCanvasView: NSView {
    // MARK: - Callbacks
    var onDocumentChanged: (() -> Void)?
    var onCameraChanged: ((CanvasCamera) -> Void)?
    var onToolStateChanged: (() -> Void)?
    var onSaveImageAsset: ((CGImage) -> String?)?
    var onLoadImageAsset: ((String) -> CGImage?)?

    // MARK: - State
    private(set) var document = BoardDocument()
    var isReadOnlyPeek: Bool = false {
        didSet {
            guard isReadOnlyPeek != oldValue else { return }
            finishActiveGestureIfNeeded()
            if isReadOnlyPeek {
                selectedStrokeIDs.removeAll()
                selectedImageID = nil
                isSpacePanHeld = false
                isF18PanHeld = false
            }
            invalidateBackingCache()
            invalidateCursor()
            needsDisplay = true
        }
    }
    var isCanvasActive: Bool = true {
        didSet {
            if !isCanvasActive {
                isSpacePanHeld = false
                isF18PanHeld = false
                finishActiveGestureIfNeeded()
            }
        }
    }
    var activeTool: CanvasTool = .pen {
        didSet {
            if activeTool != .select {
                selectedStrokeIDs.removeAll()
                selectedImageID = nil
            }
            invalidateCursor()
            onToolStateChanged?()
            needsDisplay = true
        }
    }
    var penWidth: Double = 2.5 {
        didSet {
            guard penWidth != oldValue else { return }
            invalidateCursor()
        }
    }
    var inkColor: InkColorID = .primary {
        didSet {
            guard inkColor != oldValue else { return }
            invalidateCursor()
        }
    }
    var eraserKind: EraserKind = .object {
        didSet {
            guard eraserKind != oldValue else { return }
            invalidateCursor()
        }
    }
    var isDarkMode: Bool = true {
        didSet {
            invalidateBackingCache()
            invalidateCursor()
            needsDisplay = true
        }
    }

    // Pan modifier state (Space, F18, Huion HID lower button)
    var isSpacePanHeld: Bool = false { didSet { syncTemporaryPanCursor(); onToolStateChanged?() } }
    var isF18PanHeld: Bool = false { didSet { syncTemporaryPanCursor(); onToolStateChanged?() } }

    var isEffectivelyPanning: Bool {
        if case .panning = gesture { return true }
        if isReadOnlyPeek { return false }
        return activeTool == .hand || isSpacePanHeld || isF18PanHeld || huion.snapshot.lowerButton
    }

    private let huion = HuionHIDMonitor.shared
    private var huionListenerID: UUID?
    private var suppressInkUntilTipLift: Bool = false
    private var lastTabletTimestamp: TimeInterval = 0
    private var lastTabletPoint: CGPoint?

    // Selection & internal stroke clipboard
    private var selectedStrokeIDs: Set<UUID> = []
    private var selectedImageID: UUID?
    private var copiedStrokesBuffer: [InkStroke] = []
    private var copiedPasteboardChangeCount: Int = -1

    // Gesture state machine (strict single owner from down to up!)
    private enum ResizeCorner {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private enum GestureState {
        case idle
        case panning(startScreen: CGPoint, startCenter: SIMD2<Double>, byHID: Bool)
        case inking(builder: InkStrokeBuilder)
        case erasing(lastWorld: SIMD2<Double>, beforeStrokes: [InkStroke], mutated: Bool)
        case marqueeSelect(startWorld: SIMD2<Double>, currentWorld: SIMD2<Double>)
        case movingSelection(lastWorld: SIMD2<Double>, beforeStrokes: [InkStroke], beforeImages: [ImageCard])
        case resizingImage(cardID: UUID, corner: ResizeCorner, originalFrame: CGRect, startWorld: SIMD2<Double>, beforeImages: [ImageCard])
    }

    private var gesture: GestureState = .idle

    // Rendering caches
    private var pathCache: [UUID: CGPath] = [:]
    private var imageCache: [String: CGImage] = [:]
    private var backingImage: CGImage?
    private var backingSize: CGSize = .zero
    private var backingScale: CGFloat = 2.0
    private var backingCamera: CanvasCamera = CanvasCamera()
    private var backingDarkMode: Bool = true
    private var backingReadOnlyPeek: Bool = false

    private let canvasUndoManager = UndoManager()

    override var undoManager: UndoManager? { isReadOnlyPeek ? nil : canvasUndoManager }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { !isReadOnlyPeek }
    override var acceptsFirstResponder: Bool { !isReadOnlyPeek }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        canvasUndoManager.groupsByEvent = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupHuionMonitor()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        if let id = huionListenerID {
            huion.removeListener(id)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Middle button & drawing start immediately even if window was inactive!
        true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        invalidateBackingCache()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        invalidateBackingCache()
        needsDisplay = true
    }

    // MARK: - Huion Direct HID Integration (Single-Owner Hit-Test Routing, Touch Pan Without Phantom Ink)

    func finishActiveGestureIfNeeded() {
        switch gesture {
        case .idle:
            break
        case .inking(let builder):
            let finished = builder.finish(nil)
            let oldStrokes = document.strokes
            registerUndo(oldStrokes: oldStrokes, oldImages: document.images, name: "Штрих")
            document.strokes.append(finished)
            pathCache[finished.id] = InkPathGeometry.buildRibbonPath(of: finished)
            gesture = .idle
            invalidateBackingCache()
            onDocumentChanged?()
            needsDisplay = true
        case .erasing(_, let beforeStrokes, let mutated):
            gesture = .idle
            if mutated {
                registerUndo(oldStrokes: beforeStrokes, oldImages: document.images, name: "Ластик")
                invalidateBackingCache()
                onDocumentChanged?()
            }
            needsDisplay = true
        case .movingSelection(_, let beforeStrokes, let beforeImages):
            gesture = .idle
            if beforeStrokes != document.strokes || beforeImages != document.images {
                registerUndo(oldStrokes: beforeStrokes, oldImages: beforeImages, name: "Перемещение")
                invalidateBackingCache()
                onDocumentChanged?()
            }
            needsDisplay = true
        case .resizingImage(_, _, _, _, let beforeImages):
            gesture = .idle
            if beforeImages != document.images {
                registerUndo(oldStrokes: document.strokes, oldImages: beforeImages, name: "Размер фрагмента")
                invalidateBackingCache()
                onDocumentChanged?()
            }
            needsDisplay = true
        case .panning:
            gesture = .idle
            invalidateBackingCache()
            invalidateCursor()
            onCameraChanged?(document.camera)
            onDocumentChanged?()
            needsDisplay = true
        case .marqueeSelect:
            gesture = .idle
            needsDisplay = true
        }
    }

    private func setupHuionMonitor() {
        huionListenerID = huion.addListener { [weak self] snap in
            self?.handleHuionSnapshot(snap, windowPoint: nil)
        }
    }

    /// Exposed internally for deterministic E2E testing of single-owner Huion HID routing.
    func handleHuionSnapshot(_ snap: HuionPenSnapshot, windowPoint explicitWinPoint: NSPoint?) {
        guard isCanvasActive, !isHiddenOrHasHiddenAncestor else { return }

        if !snap.tipContact {
            suppressInkUntilTipLift = false
        }

        let resolvedWinPt: NSPoint? = explicitWinPoint ?? {
            guard let win = window else { return nil }
            return win.convertPoint(fromScreen: NSEvent.mouseLocation)
        }()

        if snap.lowerButton {
            // Commit any in-progress stroke/erase cleanly before HID pan takes over
            if case .inking = gesture {
                finishActiveGestureIfNeeded()
            } else if case .erasing = gesture {
                finishActiveGestureIfNeeded()
            }
            if snap.tipContact {
                // If this canvas already owns a HID pan, keep updating it even if cursor crosses edges!
                if case .panning(let start, let startCenter, true) = gesture {
                    if let winPt = resolvedWinPt {
                        let localPt = convert(winPt, from: nil)
                        updatePan(from: start, startCenter: startCenter, current: localPt)
                    }
                } else if case .idle = gesture,
                          let winPt = resolvedWinPt,
                          isTopmostCanvasUnderWindowPoint(winPt) {
                    let localPt = convert(winPt, from: nil)
                    gesture = .panning(startScreen: localPt, startCenter: document.camera.center, byHID: true)
                }
            } else {
                // Hovering in the air with lower button held -> stop active HID pan only!
                if case .panning(_, _, true) = gesture {
                    gesture = .idle
                    invalidateBackingCache()
                    onCameraChanged?(document.camera)
                    onDocumentChanged?()
                    needsDisplay = true
                }
            }
            invalidateCursor()
            onToolStateChanged?()
        } else {
            // Lower button released: end ONLY HID-initiated pan (never interrupt regular mouse or Hand-tool pan!)
            if case .panning(_, _, true) = gesture {
                gesture = .idle
                if snap.tipContact {
                    suppressInkUntilTipLift = true
                }
                invalidateBackingCache()
                onCameraChanged?(document.camera)
                onDocumentChanged?()
                needsDisplay = true
            }
            invalidateCursor()
            onToolStateChanged?()
        }
    }

    /// Ensures only the topmost unoccluded canvas under the pointer claims a Huion pan
    /// (critical when the floating Formula Peek overlay hovers above the Lesson canvas!).
    func isTopmostCanvasUnderWindowPoint(_ winPt: NSPoint) -> Bool {
        guard let win = window, let content = win.contentView else { return false }
        let localPt = convert(winPt, from: nil)
        guard bounds.contains(localPt) else { return false }

        let ptInContentSuper: NSPoint
        if let contentSuper = content.superview {
            ptInContentSuper = contentSuper.convert(winPt, from: nil)
        } else {
            ptInContentSuper = winPt
        }
        guard let hit = content.hitTest(ptInContentSuper) else { return false }
        if hit is NSControl { return false }
        var cursor: NSView? = hit
        while let v = cursor {
            if v is NSControl { return false }
            if let canvas = v as? InfiniteCanvasView {
                return canvas === self
            }
            cursor = v.superview
        }
        return false
    }

    // MARK: - Document Load & Public Operations

    func loadDocument(_ doc: BoardDocument) {
        gesture = .idle
        selectedStrokeIDs.removeAll()
        selectedImageID = nil
        pathCache.removeAll()
        imageCache.removeAll()
        canvasUndoManager.removeAllActions()
        self.document = doc
        invalidateBackingCache()
        onCameraChanged?(doc.camera)
        needsDisplay = true
    }

    func setGridStyle(_ style: CanvasGridStyle) {
        document.gridStyle = style
        invalidateBackingCache()
        onDocumentChanged?()
        needsDisplay = true
    }

    func setZoomPercent(_ percent: Double) {
        let targetZoom = max(CanvasCamera.minZoom, min(CanvasCamera.maxZoom, percent / 100.0))
        let mid = CGPoint(x: bounds.midX, y: bounds.midY)
        let factor = targetZoom / document.camera.zoom
        document.camera.zoomAt(screenPoint: mid, viewportSize: bounds.size, factor: factor)
        invalidateBackingCache()
        invalidateCursor()
        onCameraChanged?(document.camera)
        onDocumentChanged?()
        needsDisplay = true
    }

    func zoomBy(factor: Double, around screenPoint: CGPoint? = nil) {
        let anchor = screenPoint ?? CGPoint(x: bounds.midX, y: bounds.midY)
        document.camera.zoomAt(screenPoint: anchor, viewportSize: bounds.size, factor: factor)
        invalidateBackingCache()
        invalidateCursor()
        onCameraChanged?(document.camera)
        onDocumentChanged?()
        needsDisplay = true
    }

    func resetZoomAndCenter() {
        document.camera = CanvasCamera(center: .zero, zoom: 1.0)
        invalidateBackingCache()
        invalidateCursor()
        onCameraChanged?(document.camera)
        onDocumentChanged?()
        needsDisplay = true
    }

    func clearBoard() {
        guard !document.strokes.isEmpty || !document.images.isEmpty else { return }
        let oldStrokes = document.strokes
        let oldImages = document.images
        registerUndo(oldStrokes: oldStrokes, oldImages: oldImages, name: "Очистить лист")
        document.strokes.removeAll()
        document.images.removeAll()
        selectedStrokeIDs.removeAll()
        selectedImageID = nil
        pathCache.removeAll()
        invalidateBackingCache()
        onDocumentChanged?()
        needsDisplay = true
    }

    func insertImage(
        _ cgImage: CGImage,
        logicalSize: CGSize,
        selectAfterInsert: Bool = true,
        targetScreenCenter: CGPoint? = nil
    ) {
        guard let filename = onSaveImageAsset?(cgImage) else { return }
        imageCache[filename] = cgImage

        let effectiveSize = (bounds.width > 40 && bounds.height > 40) ? bounds.size : CGSize(width: 760, height: 640)
        let visible = document.camera.visibleWorldRect(viewportSize: effectiveSize)
        var w = Double(logicalSize.width) / document.camera.zoom
        var h = Double(logicalSize.height) / document.camera.zoom
        let maxW = Double(visible.width) * 0.72
        let maxH = Double(visible.height) * 0.72
        if w > maxW && w > 1 {
            let s = maxW / w
            w *= s; h *= s
        }
        if h > maxH && h > 1 {
            let s = maxH / h
            w *= s; h *= s
        }
        let worldCenter: SIMD2<Double>
        if let screenCenter = targetScreenCenter, bounds.width > 40, bounds.height > 40 {
            worldCenter = document.camera.screenToWorld(screenCenter, viewportSize: bounds.size)
        } else {
            worldCenter = SIMD2<Double>(Double(visible.midX), Double(visible.midY))
        }
        let frame = CGRect(
            x: worldCenter.x - w * 0.5,
            y: worldCenter.y - h * 0.5,
            width: max(32, w),
            height: max(32, h)
        )
        let card = ImageCard(assetFilename: filename, frame: frame)
        let oldImages = document.images
        registerUndo(oldStrokes: document.strokes, oldImages: oldImages, name: "Вставить фрагмент")
        document.images.append(card)
        if selectAfterInsert && !isReadOnlyPeek {
            selectedImageID = card.id
            selectedStrokeIDs.removeAll()
        }
        invalidateBackingCache()
        onDocumentChanged?()
        needsDisplay = true
    }

    func performUndo() {
        guard !isReadOnlyPeek else { return }
        if canvasUndoManager.canUndo {
            canvasUndoManager.undo()
            onToolStateChanged?()
        }
    }

    func performRedo() {
        guard !isReadOnlyPeek else { return }
        if canvasUndoManager.canRedo {
            canvasUndoManager.redo()
            onToolStateChanged?()
        }
    }

    var canUndoCanvas: Bool { !isReadOnlyPeek && canvasUndoManager.canUndo }
    var canRedoCanvas: Bool { !isReadOnlyPeek && canvasUndoManager.canRedo }

    private func registerUndo(oldStrokes: [InkStroke], oldImages: [ImageCard], name: String) {
        let openedGroup = (canvasUndoManager.groupingLevel == 0 && !canvasUndoManager.isUndoing && !canvasUndoManager.isRedoing)
        if openedGroup {
            canvasUndoManager.beginUndoGrouping()
        }
        canvasUndoManager.registerUndo(withTarget: self) { target in
            let currentStrokes = target.document.strokes
            let currentImages = target.document.images
            target.document.strokes = oldStrokes
            target.document.images = oldImages
            target.selectedStrokeIDs.removeAll()
            target.selectedImageID = nil
            target.pathCache.removeAll()
            target.invalidateBackingCache()
            target.onDocumentChanged?()
            target.needsDisplay = true
            target.registerUndo(oldStrokes: currentStrokes, oldImages: currentImages, name: name)
        }
        canvasUndoManager.setActionName(name)
        if openedGroup {
            canvasUndoManager.endUndoGrouping()
        }
        onToolStateChanged?()
    }

    // MARK: - Edit Menu Commands (Responder Chain: ⌘Z, ⇧⌘Z, ⌘C, ⌘X, ⌘V, ⌘A, Delete)

    @objc func undo(_ sender: Any?) {
        performUndo()
    }

    @objc func redo(_ sender: Any?) {
        performRedo()
    }

    override func selectAll(_ sender: Any?) {
        guard !isReadOnlyPeek, !document.strokes.isEmpty else { return }
        activeTool = .select
        selectedStrokeIDs = Set(document.strokes.map(\.id))
        selectedImageID = nil
        needsDisplay = true
    }

    @objc func copy(_ sender: Any?) {
        guard !isReadOnlyPeek else { return }
        if !selectedStrokeIDs.isEmpty {
            copiedStrokesBuffer = document.strokes.filter { selectedStrokeIDs.contains($0.id) }
            copiedPasteboardChangeCount = NSPasteboard.general.changeCount
            return
        }
        if let imgID = selectedImageID,
           let card = document.images.first(where: { $0.id == imgID }),
           let cg = imageCache[card.assetFilename] ?? onLoadImageAsset?(card.assetFilename) {
            let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([nsImg])
            copiedStrokesBuffer = []
        }
    }

    @objc func cut(_ sender: Any?) {
        guard !isReadOnlyPeek else { return }
        copy(sender)
        _ = deleteSelection()
    }

    @objc func delete(_ sender: Any?) {
        guard !isReadOnlyPeek else { return }
        _ = deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        guard !isReadOnlyPeek else { return }
        let pb = NSPasteboard.general
        // If user copied strokes inside the canvas and hasn't copied anything new externally, duplicate strokes!
        if !copiedStrokesBuffer.isEmpty && pb.changeCount == copiedPasteboardChangeCount {
            let offset = 20.0 / document.camera.zoom
            let oldStrokes = document.strokes
            registerUndo(oldStrokes: oldStrokes, oldImages: document.images, name: "Вставить штрихи")
            var newIDs: Set<UUID> = []
            for var s in copiedStrokesBuffer {
                s.id = UUID()
                s.translateBy(dx: offset, dy: offset)
                document.strokes.append(s)
                pathCache[s.id] = InkPathGeometry.buildRibbonPath(of: s)
                newIDs.insert(s.id)
            }
            copiedStrokesBuffer = document.strokes.filter { newIDs.contains($0.id) }
            activeTool = .select
            selectedStrokeIDs = newIDs
            selectedImageID = nil
            invalidateBackingCache()
            onDocumentChanged?()
            needsDisplay = true
            return
        }

        if let pngData = pb.data(forType: .png), let nsImg = NSImage(data: pngData),
           let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let scale = window?.backingScaleFactor ?? 2.0
            let size = CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale)
            insertImage(cg, logicalSize: size)
            return
        }
        if let tiffData = pb.data(forType: .tiff), let nsImg = NSImage(data: tiffData),
           let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            insertImage(cg, logicalSize: nsImg.size)
            return
        }
        if let nsImg = NSImage(pasteboard: pb),
           let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            insertImage(cg, logicalSize: nsImg.size)
        }
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if isReadOnlyPeek { return false }
        switch menuItem.action {
        case #selector(undo(_:)):
            return canUndoCanvas
        case #selector(redo(_:)):
            return canRedoCanvas
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)):
            return !selectedStrokeIDs.isEmpty || selectedImageID != nil
        case #selector(selectAll(_:)):
            return !document.strokes.isEmpty
        case #selector(paste(_:)):
            if !copiedStrokesBuffer.isEmpty && NSPasteboard.general.changeCount == copiedPasteboardChangeCount {
                return true
            }
            return NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
        default:
            return true
        }
    }

    override func keyDown(with event: NSEvent) {
        if isReadOnlyPeek {
            super.keyDown(with: event)
            return
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Delete / Backspace removes selected strokes or selected image card
        if event.keyCode == 51 || event.keyCode == 117 {
            if deleteSelection() { return }
        }
        // Escape clears selection
        if event.keyCode == 53 {
            if !selectedStrokeIDs.isEmpty || selectedImageID != nil {
                selectedStrokeIDs.removeAll()
                selectedImageID = nil
                needsDisplay = true
                return
            }
        }
        // Physical keyCode single-key shortcuts (work identically in EN and RU keyboard layouts!)
        if mods.isEmpty {
            switch event.keyCode {
            case 18, 11: activeTool = .pen; return         // 1, B
            case 19, 14: activeTool = .eraser; return      // 2, E
            case 20, 37, 9: activeTool = .select; return   // 3, L, V
            case 21, 4: activeTool = .hand; return         // 4, H
            case 29: resetZoomAndCenter(); return          // 0
            case 24: zoomBy(factor: 1.25); return          // = / +
            case 27: zoomBy(factor: 0.8); return           // -
            default: break
            }
        }
        super.keyDown(with: event)
    }

    @discardableResult
    func deleteSelection() -> Bool {
        guard !selectedStrokeIDs.isEmpty || selectedImageID != nil else { return false }
        let oldStrokes = document.strokes
        let oldImages = document.images
        registerUndo(oldStrokes: oldStrokes, oldImages: oldImages, name: "Удалить выделение")
        if !selectedStrokeIDs.isEmpty {
            document.strokes.removeAll { selectedStrokeIDs.contains($0.id) }
            for id in selectedStrokeIDs { pathCache.removeValue(forKey: id) }
            selectedStrokeIDs.removeAll()
        }
        if let imgID = selectedImageID {
            document.images.removeAll { $0.id == imgID }
            selectedImageID = nil
        }
        invalidateBackingCache()
        onDocumentChanged?()
        needsDisplay = true
        return true
    }

    // MARK: - Pointer, Middle-Button, Stylus & Trackpad Events

    override func otherMouseDown(with event: NSEvent) {
        // Middle button (buttonNumber == 2): instant 1:1 pan WITHOUT stealing keyboard focus from MathAcademy!
        if event.buttonNumber == 2 {
            // Commit any active stroke/erase before panning starts
            if case .idle = gesture { } else { finishActiveGestureIfNeeded() }
            // For Huion stylus: only start panning once tip physically touches the tablet (never in hover!).
            if huion.snapshot.hasValidReport && huion.snapshot.inRange && !huion.snapshot.tipContact {
                invalidateCursor()
                onToolStateChanged?()
                return
            }
            let pt = convert(event.locationInWindow, from: nil)
            gesture = .panning(startScreen: pt, startCenter: document.camera.center, byHID: false)
            invalidateCursor()
            onToolStateChanged?()
            return
        }
        super.otherMouseDown(with: event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        if event.buttonNumber == 2 {
            let pt = convert(event.locationInWindow, from: nil)
            if huion.snapshot.hasValidReport && huion.snapshot.inRange {
                // Huion stylus: pan ONLY while tip physically touches tablet!
                if !huion.snapshot.tipContact {
                    if case .panning = gesture {
                        gesture = .idle
                        invalidateBackingCache()
                        invalidateCursor()
                        onCameraChanged?(document.camera)
                        onDocumentChanged?()
                        needsDisplay = true
                    }
                    return
                }
                // Tip is touching now: anchor pan if not yet started
                if case .panning(let start, let startCenter, _) = gesture {
                    updatePan(from: start, startCenter: startCenter, current: pt)
                } else {
                    gesture = .panning(startScreen: pt, startCenter: document.camera.center, byHID: false)
                    invalidateCursor()
                    onToolStateChanged?()
                }
                return
            }
            // Regular mouse middle-drag: always pan 1:1
            if case .panning(let start, let startCenter, _) = gesture {
                updatePan(from: start, startCenter: startCenter, current: pt)
            }
            return
        }
        super.otherMouseDragged(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 {
            if case .panning = gesture {
                gesture = .idle
                invalidateBackingCache()
                invalidateCursor()
                onToolStateChanged?()
                onCameraChanged?(document.camera)
                onDocumentChanged?()
                needsDisplay = true
            }
            return
        }
        super.otherMouseUp(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        // Only pan via HID if stylus tip is physically touching
        if case .panning(let start, let startCenter, true) = gesture, huion.snapshot.tipContact {
            let pt = convert(event.locationInWindow, from: nil)
            updatePan(from: start, startCenter: startCenter, current: pt)
            return
        }
        updateCanvasCursorIfNeeded(windowPoint: event.locationInWindow)
        super.mouseMoved(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        updateCanvasCursorIfNeeded(windowPoint: event.locationInWindow)
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        releaseCanvasCursorIfShown()
        super.mouseExited(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCanvasCursorIfNeeded(windowPoint: event.locationInWindow)
    }

    override func scrollWheel(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        // Cmd + Scroll -> smooth cursor-anchored zoom
        if event.modifierFlags.contains(.command) {
            let dy = event.hasPreciseScrollingDeltas ? Double(event.scrollingDeltaY) : Double(event.scrollingDeltaY) * 10.0
            let factor = exp(dy * 0.008)
            zoomBy(factor: factor, around: pt)
            return
        }

        // Two-finger trackpad scroll OR Hammerspoon continuous pixel scroll:
        // Apply delivered deltas 1:1 without double inertia or double axis inversion!
        let scale: Double = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
        let dx = Double(event.scrollingDeltaX) * scale
        let dy = Double(event.scrollingDeltaY) * scale
        if dx != 0 || dy != 0 {
            document.camera.center.x -= dx / document.camera.zoom
            document.camera.center.y -= dy / document.camera.zoom
            invalidateBackingCache()
            onCameraChanged?(document.camera)
            needsDisplay = true
        }
        if event.phase == .ended || event.momentumPhase == .ended || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            onDocumentChanged?()
        }
    }

    override func magnify(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let factor = max(0.5, min(2.0, 1.0 + Double(event.magnification)))
        zoomBy(factor: factor, around: pt)
    }

    override func tabletPoint(with event: NSEvent) {
        // Handle HID touch pan only while stylus physically touches tablet
        if case .panning(let start, let startCenter, true) = gesture, huion.snapshot.tipContact {
            let pt = convert(event.locationInWindow, from: nil)
            updatePan(from: start, startCenter: startCenter, current: pt)
            return
        }
        // Feed live pressure updates while actively inking
        if case .inking(let builder) = gesture {
            let pt = convert(event.locationInWindow, from: nil)
            if abs(event.timestamp - lastTabletTimestamp) > 0.0005 || lastTabletPoint != pt {
                lastTabletTimestamp = event.timestamp
                lastTabletPoint = pt
                let sample = LiveStrokeSample(
                    screenPoint: SIMD2<Double>(Double(pt.x), Double(pt.y)),
                    timestamp: event.timestamp,
                    pressure: Double(event.pressure),
                    isTablet: true
                )
                builder.append(sample)
                needsDisplay = true
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        // Read-only Peek mode: ALWAYS pan 1:1 on left-drag, NEVER draw ink, NEVER steal keyboard focus!
        if isReadOnlyPeek {
            gesture = .panning(startScreen: pt, startCenter: document.camera.center, byHID: false)
            invalidateCursor()
            return
        }

        // If pan mode is active (Hand tool, Space held, F18 held, or Huion lower button held): pan instead of ink!
        if activeTool == .hand || isSpacePanHeld || isF18PanHeld || huion.snapshot.lowerButton {
            gesture = .panning(startScreen: pt, startCenter: document.camera.center, byHID: false)
            invalidateCursor()
            onToolStateChanged?()
            return
        }

        // Guard against phantom ink after releasing Huion lower button while tip still down
        if suppressInkUntilTipLift {
            return
        }

        // Explicit click on canvas focuses canvas for keyboard shortcuts (1-4, Delete, Cmd+V)
        window?.makeFirstResponder(self)

        let worldPt = document.camera.screenToWorld(pt, viewportSize: bounds.size)

        switch activeTool {
        case .pen, .highlighter:
            let isTablet = isTabletEvent(event)
            let width = (activeTool == .highlighter) ? max(14.0, penWidth * 6.0) : penWidth
            let kind: BrushKind = (activeTool == .highlighter) ? .highlighter : .pen
            let builder = InkStrokeBuilder(
                camera: document.camera,
                viewportSize: bounds.size,
                kind: kind,
                color: inkColor,
                baseWidth: width,
                isTablet: isTablet
            )
            let sample = LiveStrokeSample(
                screenPoint: SIMD2<Double>(Double(pt.x), Double(pt.y)),
                timestamp: event.timestamp,
                pressure: isTablet ? Double(event.pressure) : 0.5,
                isTablet: isTablet
            )
            builder.begin(sample)
            gesture = .inking(builder: builder)
            needsDisplay = true

        case .eraser:
            let before = document.strokes
            let mutated = eraseAt(from: worldPt, to: worldPt)
            gesture = .erasing(lastWorld: worldPt, beforeStrokes: before, mutated: mutated)
            if mutated {
                invalidateBackingCache()
                needsDisplay = true
            }

        case .select:
            handleSelectMouseDown(screenPt: pt, worldPt: worldPt)
            invalidateCursor()

        case .hand:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let worldPt = document.camera.screenToWorld(pt, viewportSize: bounds.size)

        switch gesture {
        case .idle:
            break

        case .panning(let start, let startCenter, _):
            updatePan(from: start, startCenter: startCenter, current: pt)

        case .inking(let builder):
            let isTablet = isTabletEvent(event)
            lastTabletTimestamp = event.timestamp
            lastTabletPoint = pt
            let sample = LiveStrokeSample(
                screenPoint: SIMD2<Double>(Double(pt.x), Double(pt.y)),
                timestamp: event.timestamp,
                pressure: isTablet ? Double(event.pressure) : 0.5,
                isTablet: isTablet
            )
            builder.append(sample)
            needsDisplay = true

        case .erasing(let lastWorld, let beforeStrokes, let prevMutated):
            let didHit = eraseAt(from: lastWorld, to: worldPt)
            gesture = .erasing(lastWorld: worldPt, beforeStrokes: beforeStrokes, mutated: prevMutated || didHit)
            if didHit {
                invalidateBackingCache()
                needsDisplay = true
            }

        case .marqueeSelect(let startWorld, _):
            gesture = .marqueeSelect(startWorld: startWorld, currentWorld: worldPt)
            updateMarqueeSelection(from: startWorld, to: worldPt)
            needsDisplay = true

        case .movingSelection(let lastWorld, let beforeStrokes, let beforeImages):
            let dx = worldPt.x - lastWorld.x
            let dy = worldPt.y - lastWorld.y
            if !selectedStrokeIDs.isEmpty {
                for i in document.strokes.indices where selectedStrokeIDs.contains(document.strokes[i].id) {
                    document.strokes[i].translateBy(dx: dx, dy: dy)
                    pathCache.removeValue(forKey: document.strokes[i].id)
                }
            }
            if let imgID = selectedImageID, let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                document.images[idx].x += dx
                document.images[idx].y += dy
            }
            gesture = .movingSelection(lastWorld: worldPt, beforeStrokes: beforeStrokes, beforeImages: beforeImages)
            invalidateBackingCache()
            needsDisplay = true

        case .resizingImage(let cardID, let corner, let originalFrame, let startWorld, let beforeImages):
            if let idx = document.images.firstIndex(where: { $0.id == cardID }) {
                let updated = resizedFrame(original: originalFrame, corner: corner, delta: worldPt - startWorld)
                document.images[idx].frame = updated
                invalidateBackingCache()
                needsDisplay = true
            }
            _ = beforeImages
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        switch gesture {
        case .idle:
            break

        case .panning:
            gesture = .idle
            invalidateBackingCache()
            invalidateCursor()
            onToolStateChanged?()
            onCameraChanged?(document.camera)
            onDocumentChanged?()
            needsDisplay = true

        case .inking(let builder):
            let isTablet = isTabletEvent(event)
            let sample = LiveStrokeSample(
                screenPoint: SIMD2<Double>(Double(pt.x), Double(pt.y)),
                timestamp: event.timestamp,
                pressure: isTablet ? Double(event.pressure) : 0.5,
                isTablet: isTablet
            )
            let finished = builder.finish(sample)
            let oldStrokes = document.strokes
            registerUndo(oldStrokes: oldStrokes, oldImages: document.images, name: "Штрих")
            document.strokes.append(finished)
            pathCache[finished.id] = InkPathGeometry.buildRibbonPath(of: finished)
            gesture = .idle
            invalidateBackingCache()
            onDocumentChanged?()
            needsDisplay = true

        case .erasing(_, let beforeStrokes, let mutated):
            gesture = .idle
            if mutated {
                registerUndo(oldStrokes: beforeStrokes, oldImages: document.images, name: "Ластик")
                onDocumentChanged?()
            }
            needsDisplay = true

        case .marqueeSelect:
            gesture = .idle
            invalidateCursor()
            needsDisplay = true

        case .movingSelection(_, let beforeStrokes, let beforeImages):
            gesture = .idle
            if beforeStrokes != document.strokes || beforeImages != document.images {
                registerUndo(oldStrokes: beforeStrokes, oldImages: beforeImages, name: "Перемещение")
                onDocumentChanged?()
            }
            invalidateCursor()
            needsDisplay = true

        case .resizingImage(_, _, _, _, let beforeImages):
            gesture = .idle
            if beforeImages != document.images {
                registerUndo(oldStrokes: document.strokes, oldImages: beforeImages, name: "Размер фрагмента")
                onDocumentChanged?()
            }
            invalidateCursor()
            needsDisplay = true
        }
    }

    private func updatePan(from start: CGPoint, startCenter: SIMD2<Double>, current: CGPoint) {
        let dx = Double(current.x - start.x)
        let dy = Double(current.y - start.y)
        document.camera.center.x = startCenter.x - dx / document.camera.zoom
        document.camera.center.y = startCenter.y - dy / document.camera.zoom
        invalidateBackingCache()
        onCameraChanged?(document.camera)
        needsDisplay = true
    }

    private func isTabletEvent(_ event: NSEvent) -> Bool {
        if event.subtype == .tabletPoint || event.subtype == .tabletProximity {
            return true
        }
        return huion.snapshot.inRange && huion.snapshot.tipContact
    }

    // MARK: - Selection, Image Resize & Eraser Helpers

    private func handleSelectMouseDown(screenPt: CGPoint, worldPt: SIMD2<Double>) {
        // 1. Check resize handles or delete badge on currently selected ImageCard
        if let imgID = selectedImageID, let card = document.images.first(where: { $0.id == imgID }) {
            let screenRect = document.camera.worldRectToScreen(card.frame, viewportSize: bounds.size)
            if let corner = hitTestResizeHandle(screenPt: screenPt, cardScreenRect: screenRect) {
                gesture = .resizingImage(
                    cardID: imgID,
                    corner: corner,
                    originalFrame: card.frame,
                    startWorld: worldPt,
                    beforeImages: document.images
                )
                return
            }
            // Click inside selected image -> move it
            if card.frame.contains(CGPoint(x: worldPt.x, y: worldPt.y)) {
                gesture = .movingSelection(lastWorld: worldPt, beforeStrokes: document.strokes, beforeImages: document.images)
                return
            }
        }

        // 2. Check if clicking inside already-selected strokes bounds -> move group
        if !selectedStrokeIDs.isEmpty {
            let unionRect = selectedStrokesBounds()
            if unionRect.insetBy(dx: -8 / document.camera.zoom, dy: -8 / document.camera.zoom)
                .contains(CGPoint(x: worldPt.x, y: worldPt.y)) {
                gesture = .movingSelection(lastWorld: worldPt, beforeStrokes: document.strokes, beforeImages: document.images)
                return
            }
        }

        // 3. Hit-test top stroke
        let hitRadius = 8.0 / document.camera.zoom
        if let hitStroke = document.strokes.reversed().first(where: {
            InkPathGeometry.strokeIntersectsSegment($0, a: worldPt, b: worldPt, eraserRadius: hitRadius)
        }) {
            selectedStrokeIDs = [hitStroke.id]
            selectedImageID = nil
            gesture = .movingSelection(lastWorld: worldPt, beforeStrokes: document.strokes, beforeImages: document.images)
            needsDisplay = true
            return
        }

        // 4. Hit-test top ImageCard
        if let hitCard = document.images.reversed().first(where: {
            $0.frame.contains(CGPoint(x: worldPt.x, y: worldPt.y))
        }) {
            selectedImageID = hitCard.id
            selectedStrokeIDs.removeAll()
            gesture = .movingSelection(lastWorld: worldPt, beforeStrokes: document.strokes, beforeImages: document.images)
            needsDisplay = true
            return
        }

        // 5. Empty space -> marquee drag select
        selectedStrokeIDs.removeAll()
        selectedImageID = nil
        gesture = .marqueeSelect(startWorld: worldPt, currentWorld: worldPt)
        needsDisplay = true
    }

    private func updateMarqueeSelection(from a: SIMD2<Double>, to b: SIMD2<Double>) {
        let rect = CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
        selectedStrokeIDs = Set(document.strokes.compactMap { s in
            s.worldBounds.intersects(rect) ? s.id : nil
        })
        selectedImageID = document.images.reversed().first(where: { $0.frame.intersects(rect) })?.id
    }

    private func hitTestResizeHandle(screenPt: CGPoint, cardScreenRect r: CGRect) -> ResizeCorner? {
        let corners: [(ResizeCorner, CGPoint)] = [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY))
        ]
        for (corner, pt) in corners {
            if hypot(screenPt.x - pt.x, screenPt.y - pt.y) <= 10.0 {
                return corner
            }
        }
        return nil
    }

    private func resizedFrame(original: CGRect, corner: ResizeCorner, delta: SIMD2<Double>) -> CGRect {
        let aspect = max(0.05, original.width / max(1, original.height))
        let minW: CGFloat = 36
        var newW = original.width
        switch corner {
        case .bottomRight, .topRight:
            newW = max(minW, original.width + CGFloat(delta.x))
        case .bottomLeft, .topLeft:
            newW = max(minW, original.width - CGFloat(delta.x))
        }
        let newH = newW / aspect
        switch corner {
        case .bottomRight:
            return CGRect(x: original.minX, y: original.minY, width: newW, height: newH)
        case .topRight:
            return CGRect(x: original.minX, y: original.maxY - newH, width: newW, height: newH)
        case .bottomLeft:
            return CGRect(x: original.maxX - newW, y: original.minY, width: newW, height: newH)
        case .topLeft:
            return CGRect(x: original.maxX - newW, y: original.maxY - newH, width: newW, height: newH)
        }
    }

    private func eraseAt(from a: SIMD2<Double>, to b: SIMD2<Double>) -> Bool {
        let radiusWorld = (eraserKind == .object ? 10.0 : 12.0) / document.camera.zoom
        var mutated = false

        if eraserKind == .object {
            let beforeCount = document.strokes.count
            document.strokes.removeAll { stroke in
                let hit = InkPathGeometry.strokeIntersectsSegment(stroke, a: a, b: b, eraserRadius: radiusWorld)
                if hit { pathCache.removeValue(forKey: stroke.id) }
                return hit
            }
            mutated = document.strokes.count != beforeCount
        } else {
            var updated: [InkStroke] = []
            updated.reserveCapacity(document.strokes.count)
            for stroke in document.strokes {
                if let pieces = InkPathGeometry.erasePartial(from: stroke, a: a, b: b, eraserRadius: radiusWorld) {
                    mutated = true
                    pathCache.removeValue(forKey: stroke.id)
                    updated.append(contentsOf: pieces)
                } else {
                    updated.append(stroke)
                }
            }
            if mutated {
                document.strokes = updated
            }
        }
        return mutated
    }

    private func selectedStrokesBounds() -> CGRect {
        var rect: CGRect?
        for s in document.strokes where selectedStrokeIDs.contains(s.id) {
            rect = rect.map { $0.union(s.worldBounds) } ?? s.worldBounds
        }
        return rect ?? .zero
    }

    // MARK: - Hit-Tested Freeform Tool Cursors (Never Override Floating Islands, WebView Links, Buttons, or Resize Handles!)

    private var cursorTrackingArea: NSTrackingArea?
    private var isShowingCanvasCursor: Bool = false
    private var lastAppliedCanvasCursor: NSCursor?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    private func syncTemporaryPanCursor() {
        invalidateCursor()
    }

    private func invalidateCursor() {
        updateCanvasCursorIfNeeded()
    }

    func isPointerDirectlyOverSelf(windowPoint: NSPoint? = nil) -> Bool {
        guard isCanvasActive, !isHiddenOrHasHiddenAncestor,
              let win = window, let contentView = win.contentView else {
            return false
        }
        let winPt = windowPoint ?? win.mouseLocationOutsideOfEventStream
        let ptInContent = contentView.convert(winPt, from: nil)
        guard contentView.bounds.contains(ptInContent) else { return false }
        return contentView.hitTest(ptInContent) === self
    }

    /// Exposed internally for deterministic E2E cursor verification across all canvas tools.
    func desiredCanvasCursor(windowPoint: NSPoint? = nil) -> NSCursor {
        if case .panning = gesture {
            return .closedHand
        } else if case .movingSelection = gesture {
            return .closedHand
        } else if case .resizingImage(_, let corner, _, _, _) = gesture {
            return CanvasCursorFactory.diagonalResizeCursor(nwse: corner == .topLeft || corner == .bottomRight)
        } else if isReadOnlyPeek || activeTool == .hand || isSpacePanHeld || isF18PanHeld || huion.snapshot.lowerButton {
            return .openHand
        }

        switch activeTool {
        case .pen:
            return CanvasCursorFactory.penCursor(
                color: inkColor,
                penWidth: penWidth,
                zoom: document.camera.zoom,
                isDark: isDarkMode
            )
        case .highlighter:
            return CanvasCursorFactory.highlighterCursor(
                color: inkColor,
                zoom: document.camera.zoom,
                isDark: isDarkMode
            )
        case .eraser:
            return CanvasCursorFactory.eraserCursor(
                kind: eraserKind,
                isDark: isDarkMode
            )
        case .select:
            if let win = window {
                let winPt = windowPoint ?? win.mouseLocationOutsideOfEventStream
                let ptInSelf = convert(winPt, from: nil)
                let worldPt = document.camera.screenToWorld(ptInSelf, viewportSize: bounds.size)
                if let selID = selectedImageID,
                   let card = document.images.first(where: { $0.id == selID }) {
                    let cardRect = document.camera.worldRectToScreen(card.frame, viewportSize: bounds.size)
                    if let corner = hitTestResizeHandle(screenPt: ptInSelf, cardScreenRect: cardRect) {
                        return CanvasCursorFactory.diagonalResizeCursor(nwse: corner == .topLeft || corner == .bottomRight)
                    }
                    if card.frame.contains(CGPoint(x: worldPt.x, y: worldPt.y)) {
                        return .openHand
                    }
                }
                if !selectedStrokeIDs.isEmpty {
                    let unionRect = selectedStrokesBounds()
                    if unionRect.insetBy(dx: -8 / document.camera.zoom, dy: -8 / document.camera.zoom)
                        .contains(CGPoint(x: worldPt.x, y: worldPt.y)) {
                        return .openHand
                    }
                }
            }
            return CanvasCursorFactory.lassoCursor()
        case .hand:
            return .openHand
        }
    }

    private func updateCanvasCursorIfNeeded(windowPoint: NSPoint? = nil) {
        if case .idle = gesture {
            if isPointerDirectlyOverSelf(windowPoint: windowPoint) {
                let desired = desiredCanvasCursor(windowPoint: windowPoint)
                if !isShowingCanvasCursor || lastAppliedCanvasCursor !== desired || NSCursor.current !== desired {
                    desired.set()
                    lastAppliedCanvasCursor = desired
                }
                isShowingCanvasCursor = true
            } else {
                releaseCanvasCursorIfShown(windowPoint: windowPoint)
            }
        } else {
            let desired = desiredCanvasCursor(windowPoint: windowPoint)
            if lastAppliedCanvasCursor !== desired || NSCursor.current !== desired {
                desired.set()
                lastAppliedCanvasCursor = desired
            }
            isShowingCanvasCursor = true
        }
    }

    private func releaseCanvasCursorIfShown(windowPoint: NSPoint? = nil) {
        guard isShowingCanvasCursor else { return }
        let applied = lastAppliedCanvasCursor
        isShowingCanvasCursor = false
        lastAppliedCanvasCursor = nil
        // If another view with its own cursor (e.g. Formula Peek / island resize handle) is directly under pointer, don't override it!
        if let win = window, let contentView = win.contentView {
            let winPt = windowPoint ?? win.mouseLocationOutsideOfEventStream
            let ptInContent = contentView.convert(winPt, from: nil)
            if let hit = contentView.hitTest(ptInContent), String(describing: type(of: hit)).contains("Resize") {
                return
            }
        }
        let cur = NSCursor.current
        if (applied != nil && cur === applied) ||
           cur === NSCursor.crosshair || cur === NSCursor.openHand || cur === NSCursor.closedHand {
            NSCursor.arrow.set()
        }
    }

    // MARK: - Drawing & Offscreen Backing Cache

    private func invalidateBackingCache() {
        backingImage = nil
    }

    private func resolveColor(_ id: InkColorID, dark: Bool, isHighlighter: Bool) -> CGColor {
        InkColorPalette.nsColor(id, dark: dark, isHighlighter: isHighlighter).cgColor
    }

    private func cachedPath(for stroke: InkStroke) -> CGPath {
        if let existing = pathCache[stroke.id] {
            return existing
        }
        let built = InkPathGeometry.buildRibbonPath(of: stroke)
        pathCache[stroke.id] = built
        return built
    }

    private func ensureBackingCache() -> CGImage? {
        let scale = window?.backingScaleFactor ?? 2.0
        let size = bounds.size
        guard size.width > 2 && size.height > 2 else { return nil }

        if let img = backingImage,
           backingSize == size,
           backingScale == scale,
           backingCamera == document.camera,
           backingDarkMode == isDarkMode,
           backingReadOnlyPeek == isReadOnlyPeek {
            return img
        }

        let pxW = Int(ceil(size.width * scale))
        let pxH = Int(ceil(size.height * scale))
        guard pxW > 0, pxH > 0,
              let ctx = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else {
            return nil
        }

        // Flip to match NSView isFlipped = true
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        renderStaticScene(in: ctx, size: size)

        let built = ctx.makeImage()
        backingImage = built
        backingSize = size
        backingScale = scale
        backingCamera = document.camera
        backingDarkMode = isDarkMode
        backingReadOnlyPeek = isReadOnlyPeek
        return built
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let isInteractingCamera: Bool
        if case .panning = gesture { isInteractingCamera = true } else { isInteractingCamera = false }

        if !isInteractingCamera, let cached = ensureBackingCache() {
            // Flip CGImage drawing in flipped NSView context
            ctx.saveGState()
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cached, in: bounds)
            ctx.restoreGState()
        } else {
            renderStaticScene(in: ctx, size: bounds.size)
        }

        // Draw active live stroke on top in world space
        if !isReadOnlyPeek, case .inking(let builder) = gesture {
            let live = builder.previewStroke()
            ctx.saveGState()
            applyCameraTransform(ctx, size: bounds.size)
            drawStroke(live, in: ctx, useCache: false)
            ctx.restoreGState()
        }

        // Draw selection chrome in crisp screen space (constant handle size at any zoom!)
        if !isReadOnlyPeek {
            drawSelectionOverlays(in: ctx)
        }
    }

    private func renderStaticScene(in ctx: CGContext, size: CGSize) {
        if isReadOnlyPeek {
            // Transparent surface for floating Liquid Glass Peek overlay — no opaque paper or grid!
            ctx.clear(CGRect(origin: .zero, size: size))
        } else {
            // 1. Paper background (exact sRGB Liquid Glass surface harmony)
            let bg = isDarkMode
                ? NSColor(srgbRed: 0.110, green: 0.114, blue: 0.125, alpha: 1.0) // #1C1D20
                : NSColor(srgbRed: 0.973, green: 0.973, blue: 0.965, alpha: 1.0) // #F8F8F6
            ctx.setFillColor(bg.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            // 2. Adaptive world-space dot or graph grid
            drawAdaptiveGrid(in: ctx, size: size)
        }

        let visibleWorld = document.camera.visibleWorldRect(viewportSize: size)

        ctx.saveGState()
        applyCameraTransform(ctx, size: size)

        // 3. Snipped / pasted ImageCards (beneath strokes so user writes cleanly ON TOP of graphs!)
        for card in document.images where card.frame.intersects(visibleWorld) {
            drawImageCard(card, in: ctx)
        }

        // 4. Highlighters (behind pen ink)
        for stroke in document.strokes where stroke.kind == .highlighter && stroke.worldBounds.intersects(visibleWorld) {
            drawStroke(stroke, in: ctx, useCache: true)
        }

        // 5. Pen strokes
        for stroke in document.strokes where stroke.kind == .pen && stroke.worldBounds.intersects(visibleWorld) {
            drawStroke(stroke, in: ctx, useCache: true)
        }

        ctx.restoreGState()
    }

    private func applyCameraTransform(_ ctx: CGContext, size: CGSize) {
        ctx.translateBy(x: size.width * 0.5, y: size.height * 0.5)
        ctx.scaleBy(x: document.camera.zoom, y: document.camera.zoom)
        ctx.translateBy(x: -document.camera.center.x, y: -document.camera.center.y)
    }

    private func drawAdaptiveGrid(in ctx: CGContext, size: CGSize) {
        guard document.gridStyle != .blank else { return }
        let zoom = document.camera.zoom
        let baseStep = 24.0
        var step = baseStep
        while step * zoom < 18.0 { step *= 2.0 }
        while step * zoom > 44.0 { step *= 0.5 }

        let visible = document.camera.visibleWorldRect(viewportSize: size)
        let startX = floor(Double(visible.minX) / step) * step
        let endX = Double(visible.maxX) + step
        let startY = floor(Double(visible.minY) / step) * step
        let endY = Double(visible.maxY) + step

        if document.gridStyle == .dots {
            let dotColor = isDarkMode
                ? NSColor(srgbRed: 0.224, green: 0.231, blue: 0.251, alpha: 1.0) // #393B40
                : NSColor(srgbRed: 0.843, green: 0.851, blue: 0.839, alpha: 1.0) // #D7D9D6
            ctx.setFillColor(dotColor.cgColor)
            let radius: CGFloat = 0.65

            var y = startY
            while y <= endY {
                let sy = (y - document.camera.center.y) * zoom + Double(size.height) * 0.5
                var x = startX
                while x <= endX {
                    let sx = (x - document.camera.center.x) * zoom + Double(size.width) * 0.5
                    ctx.fillEllipse(in: CGRect(x: sx - Double(radius), y: sy - Double(radius), width: Double(radius * 2), height: Double(radius * 2)))
                    x += step
                }
                y += step
            }
        } else if document.gridStyle == .grid {
            let lineColor = isDarkMode
                ? NSColor(srgbRed: 0.145, green: 0.153, blue: 0.173, alpha: 1.0)
                : NSColor(srgbRed: 0.895, green: 0.895, blue: 0.875, alpha: 1.0)
            ctx.setStrokeColor(lineColor.cgColor)
            ctx.setLineWidth(1.0 / (window?.backingScaleFactor ?? 2.0))

            var x = startX
            while x <= endX {
                let sx = (x - document.camera.center.x) * zoom + Double(size.width) * 0.5
                ctx.move(to: CGPoint(x: sx, y: 0))
                ctx.addLine(to: CGPoint(x: sx, y: Double(size.height)))
                x += step
            }
            var y = startY
            while y <= endY {
                let sy = (y - document.camera.center.y) * zoom + Double(size.height) * 0.5
                ctx.move(to: CGPoint(x: 0, y: sy))
                ctx.addLine(to: CGPoint(x: Double(size.width), y: sy))
                y += step
            }
            ctx.strokePath()
        }
    }

    private func drawImageCard(_ card: ImageCard, in ctx: CGContext) {
        let cg: CGImage?
        if let hit = imageCache[card.assetFilename] {
            cg = hit
        } else if let loaded = onLoadImageAsset?(card.assetFilename) {
            imageCache[card.assetFilename] = loaded
            cg = loaded
        } else {
            cg = nil
        }

        guard let cg else { return }
        let r = card.frame
        ctx.saveGState()
        // Subtle rounded clip + hairline border
        let cornerR = min(6.0 / document.camera.zoom, min(r.width, r.height) * 0.1)
        let clipPath = CGPath(roundedRect: r, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        // Un-flip image inside flipped context
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.setStrokeColor((isDarkMode ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.12)).cgColor)
        ctx.setLineWidth(1.0 / document.camera.zoom)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawStroke(_ stroke: InkStroke, in ctx: CGContext, useCache: Bool) {
        let path = useCache ? cachedPath(for: stroke) : InkPathGeometry.buildRibbonPath(of: stroke)
        ctx.saveGState()
        if stroke.kind == .highlighter && !isDarkMode {
            ctx.setBlendMode(.multiply)
        }
        ctx.setFillColor(resolveColor(stroke.color, dark: isDarkMode, isHighlighter: stroke.kind == .highlighter))
        ctx.addPath(path)
        ctx.fillPath(using: .winding)
        ctx.restoreGState()
    }

    private func drawSelectionOverlays(in ctx: CGContext) {
        let accent = NSColor.controlAccentColor

        if !selectedStrokeIDs.isEmpty {
            let worldRect = selectedStrokesBounds()
            let screenRect = document.camera.worldRectToScreen(worldRect, viewportSize: bounds.size).insetBy(dx: -6, dy: -6)
            ctx.saveGState()
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.stroke(screenRect)
            ctx.restoreGState()
        }

        if let imgID = selectedImageID, let card = document.images.first(where: { $0.id == imgID }) {
            let screenRect = document.camera.worldRectToScreen(card.frame, viewportSize: bounds.size)
            ctx.saveGState()
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.8)
            ctx.stroke(screenRect)

            let handlePts = [
                CGPoint(x: screenRect.minX, y: screenRect.minY),
                CGPoint(x: screenRect.maxX, y: screenRect.minY),
                CGPoint(x: screenRect.minX, y: screenRect.maxY),
                CGPoint(x: screenRect.maxX, y: screenRect.maxY)
            ]
            for hp in handlePts {
                let hr = CGRect(x: hp.x - 4.5, y: hp.y - 4.5, width: 9, height: 9)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: hr)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(1.6)
                ctx.strokeEllipse(in: hr)
            }
            ctx.restoreGState()
        }

        if case .marqueeSelect(let startWorld, let currentWorld) = gesture {
            let a = document.camera.worldToScreen(startWorld, viewportSize: bounds.size)
            let b = document.camera.worldToScreen(currentWorld, viewportSize: bounds.size)
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            ctx.saveGState()
            ctx.setFillColor(accent.withAlphaComponent(0.12).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.2)
            ctx.stroke(rect)
            ctx.restoreGState()
        }
    }
}
