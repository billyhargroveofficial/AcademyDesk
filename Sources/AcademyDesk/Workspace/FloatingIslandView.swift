import AppKit
import QuartzCore

/// Horizontal edge on which a `FloatingIslandView` exposes its independent horizontal resize grip.
enum IslandResizeEdge: Equatable {
    case right // Left-side island: drag right edge rightward to widen (+dx)
    case left  // Right-side island: drag left edge leftward to widen (-dx)
}

/// Vertical drag strip for independently resizing a floating Liquid Glass island horizontally.
@MainActor
private final class IslandHorizontalResizeEdgeView: NSView {
    var resizeEdge: IslandResizeEdge = .right
    var onDragBegan: (() -> Void)?
    var onDragChanged: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private var dragStartX: CGFloat?
    private var isHovered: Bool = false { didSet { needsDisplay = true } }
    var isDarkMode: Bool = true { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        if dragStartX == nil { isHovered = false }
    }

    override func mouseDown(with event: NSEvent) {
        dragStartX = NSEvent.mouseLocation.x
        isHovered = true
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startX = dragStartX else { return }
        let dx = NSEvent.mouseLocation.x - startX
        let normalizedDelta = (resizeEdge == .right) ? dx : -dx
        onDragChanged?(normalizedDelta)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartX = nil
        isHovered = false
        onDragEnded?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let alpha: CGFloat = isHovered ? (isDarkMode ? 0.48 : 0.40) : (isDarkMode ? 0.18 : 0.16)
        let color = (isDarkMode ? NSColor.white : NSColor.black).withAlphaComponent(alpha)
        let pillH: CGFloat = isHovered ? 44 : 28
        let pillW: CGFloat = 3.0
        let rect = CGRect(
            x: bounds.midX - pillW * 0.5,
            y: bounds.midY - pillH * 0.5,
            width: pillW,
            height: pillH
        )
        let path = CGPath(roundedRect: rect, cornerWidth: pillW * 0.5, cornerHeight: pillW * 0.5, transform: nil)
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
    }
}

/// Top-edge horizontal drag strip for resizing the Calculator island vertically in scientific mode.
@MainActor
private final class IslandVerticalResizeEdgeView: NSView {
    var onDragBegan: (() -> Void)?
    var onDragChanged: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private var dragStartY: CGFloat?
    private var isHovered: Bool = false { didSet { needsDisplay = true } }
    var isDarkMode: Bool = true { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func resetCursorRects() {
        guard !isHidden else { return }
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { if dragStartY == nil { isHovered = false } }

    override func mouseDown(with event: NSEvent) {
        dragStartY = NSEvent.mouseLocation.y
        isHovered = true
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startY = dragStartY else { return }
        onDragChanged?(NSEvent.mouseLocation.y - startY)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartY = nil
        isHovered = false
        onDragEnded?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let alpha: CGFloat = isHovered ? (isDarkMode ? 0.50 : 0.42) : (isDarkMode ? 0.24 : 0.20)
        let color = (isDarkMode ? NSColor.white : NSColor.black).withAlphaComponent(alpha)
        let pillW: CGFloat = isHovered ? 44 : 28
        let pillH: CGFloat = 3.0
        // Shifted cleanly to 5 pt below top edge so it separates crisply from the specular Liquid Glass rim!
        let rect = CGRect(
            x: bounds.midX - pillW * 0.5,
            y: bounds.height - 5.0 - pillH,
            width: pillW,
            height: pillH
        )
        let path = CGPath(roundedRect: rect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
    }
}

/// Reusable macOS 27 Liquid Glass floating island card that floats over the infinite canvas.
/// Single seamless `cornerRadius = 22` Liquid Glass silhouette (zero double border!),
/// supporting independent horizontal resize from either `.right` or `.left` edge + optional top vertical resize!
@MainActor
final class FloatingIslandView: NSView {
    static let outerCornerRadius: CGFloat = 22

    var onHorizontalResizeBegan: (() -> Void)?
    var onHorizontalResizeChanged: ((CGFloat) -> Void)?
    var onHorizontalResizeEnded: (() -> Void)?

    var onVerticalResizeBegan: (() -> Void)?
    var onVerticalResizeChanged: ((CGFloat) -> Void)?
    var onVerticalResizeEnded: (() -> Void)?

    var resizeEdge: IslandResizeEdge {
        didSet {
            guard resizeEdge != oldValue else { return }
            updateHorizontalHandleAnchor()
        }
    }

    private var glassSurfaceView: NSView!
    private let contentClipView = NSView()
    private let horizontalResizeHandle = IslandHorizontalResizeEdgeView()
    private var horizontalHandleEdgeConstraint: NSLayoutConstraint?
    private let topResizeHandle = IslandVerticalResizeEdgeView()
    private let allowsVerticalTopResize: Bool

    var contentHostView: NSView { contentClipView }

    init(resizeEdge: IslandResizeEdge = .right, allowsVerticalTopResize: Bool = false) {
        self.resizeEdge = resizeEdge
        self.allowsVerticalTopResize = allowsVerticalTopResize
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor
        buildHierarchy()
        applyDarkMode(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildHierarchy() {
        contentClipView.wantsLayer = true
        contentClipView.layer?.cornerRadius = Self.outerCornerRadius
        contentClipView.layer?.cornerCurve = .continuous
        contentClipView.layer?.masksToBounds = true
        contentClipView.layer?.backgroundColor = NSColor.clear.cgColor
        contentClipView.translatesAutoresizingMaskIntoConstraints = false

        glassSurfaceView = GlassChromeFactory.makeSurface(
            containing: contentClipView,
            cornerRadius: Self.outerCornerRadius,
            interactive: false
        )
        addSubview(glassSurfaceView)
        NSLayoutConstraint.activate([
            glassSurfaceView.topAnchor.constraint(equalTo: topAnchor),
            glassSurfaceView.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassSurfaceView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurfaceView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        // Compact 8 pt horizontal resize grip positioned right at the outer seam so it NEVER steals WebView scrollbar clicks!
        horizontalResizeHandle.resizeEdge = resizeEdge
        horizontalResizeHandle.translatesAutoresizingMaskIntoConstraints = false
        horizontalResizeHandle.onDragBegan = { [weak self] in self?.onHorizontalResizeBegan?() }
        horizontalResizeHandle.onDragChanged = { [weak self] delta in self?.onHorizontalResizeChanged?(delta) }
        horizontalResizeHandle.onDragEnded = { [weak self] in self?.onHorizontalResizeEnded?() }
        addSubview(horizontalResizeHandle)

        NSLayoutConstraint.activate([
            horizontalResizeHandle.topAnchor.constraint(equalTo: topAnchor, constant: 28),
            horizontalResizeHandle.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -28),
            horizontalResizeHandle.widthAnchor.constraint(equalToConstant: 8)
        ])
        updateHorizontalHandleAnchor()

        if allowsVerticalTopResize {
            topResizeHandle.translatesAutoresizingMaskIntoConstraints = false
            topResizeHandle.onDragBegan = { [weak self] in self?.onVerticalResizeBegan?() }
            topResizeHandle.onDragChanged = { [weak self] dy in self?.onVerticalResizeChanged?(dy) }
            topResizeHandle.onDragEnded = { [weak self] in self?.onVerticalResizeEnded?() }
            addSubview(topResizeHandle)

            NSLayoutConstraint.activate([
                topResizeHandle.topAnchor.constraint(equalTo: topAnchor),
                topResizeHandle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 36),
                topResizeHandle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -36),
                topResizeHandle.heightAnchor.constraint(equalToConstant: 12)
            ])
        }
    }

    private func updateHorizontalHandleAnchor() {
        horizontalResizeHandle.resizeEdge = resizeEdge
        horizontalHandleEdgeConstraint?.isActive = false
        switch resizeEdge {
        case .right:
            horizontalHandleEdgeConstraint = horizontalResizeHandle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2)
        case .left:
            horizontalHandleEdgeConstraint = horizontalResizeHandle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -2)
        }
        horizontalHandleEdgeConstraint?.isActive = true
        window?.invalidateCursorRects(for: horizontalResizeHandle)
    }

    func setVerticalResizeEnabled(_ enabled: Bool) {
        guard allowsVerticalTopResize else { return }
        topResizeHandle.isHidden = !enabled
        window?.invalidateCursorRects(for: topResizeHandle)
    }

    func setEmbeddedView(_ child: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        contentClipView.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: contentClipView.topAnchor),
            child.bottomAnchor.constraint(equalTo: contentClipView.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: contentClipView.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: contentClipView.trailingAnchor)
        ])
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: Self.outerCornerRadius,
            cornerHeight: Self.outerCornerRadius,
            transform: nil
        )
    }

    func applyDarkMode(_ dark: Bool) {
        horizontalResizeHandle.isDarkMode = dark
        topResizeHandle.isDarkMode = dark
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = dark ? 0.36 : 0.16
        layer?.shadowRadius = dark ? 16 : 14
        layer?.shadowOffset = CGSize(width: 0, height: -4)
    }
}
