import AppKit
import QuartzCore

/// Non-focus-stealing button for controls inside the floating Formula Peek overlay.
/// Clicking `Edit`, `×`, or zoom controls must NEVER pull firstResponder away from Lesson or MathAcademy!
@MainActor
private final class NonFocusingButton: NSButton {
    var horizontalPadding: CGFloat = 0
    override var acceptsFirstResponder: Bool { false }
    override func becomeFirstResponder() -> Bool { false }
    override var intrinsicContentSize: NSSize {
        var s = super.intrinsicContentSize
        if horizontalPadding > 0 {
            s.width += horizontalPadding * 2
        }
        return s
    }
}

@MainActor
private final class PassThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Applies soft horizontal + vertical edge feathering (`CAGradientLayer` alpha masks)
/// so panned formulas dissolve gracefully into the Liquid Glass frame without hurting center sharpness.
@MainActor
private final class FeatheredEdgeContainerView: NSView {
    private let horizontalHost = NSView()
    let canvasHost = NSView()

    private let verticalMask = CAGradientLayer()
    private let horizontalMask = CAGradientLayer()
    var featherWidth: CGFloat = 8.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        horizontalHost.wantsLayer = true
        horizontalHost.layer?.masksToBounds = true
        horizontalHost.layer?.backgroundColor = NSColor.clear.cgColor
        horizontalHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(horizontalHost)

        canvasHost.wantsLayer = true
        canvasHost.layer?.backgroundColor = NSColor.clear.cgColor
        canvasHost.translatesAutoresizingMaskIntoConstraints = false
        horizontalHost.addSubview(canvasHost)

        NSLayoutConstraint.activate([
            horizontalHost.topAnchor.constraint(equalTo: topAnchor),
            horizontalHost.bottomAnchor.constraint(equalTo: bottomAnchor),
            horizontalHost.leadingAnchor.constraint(equalTo: leadingAnchor),
            horizontalHost.trailingAnchor.constraint(equalTo: trailingAnchor),

            canvasHost.topAnchor.constraint(equalTo: horizontalHost.topAnchor),
            canvasHost.bottomAnchor.constraint(equalTo: horizontalHost.bottomAnchor),
            canvasHost.leadingAnchor.constraint(equalTo: horizontalHost.leadingAnchor),
            canvasHost.trailingAnchor.constraint(equalTo: horizontalHost.trailingAnchor)
        ])

        verticalMask.startPoint = CGPoint(x: 0.5, y: 0.0)
        verticalMask.endPoint = CGPoint(x: 0.5, y: 1.0)
        horizontalMask.startPoint = CGPoint(x: 0.0, y: 0.5)
        horizontalMask.endPoint = CGPoint(x: 1.0, y: 0.5)

        let clear = NSColor.clear.cgColor
        let opaque = NSColor.black.cgColor
        verticalMask.colors = [clear, opaque, opaque, clear]
        horizontalMask.colors = [clear, opaque, opaque, clear]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateFeatherMasks()
    }

    func updateFeatherMasks() {
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if increaseContrast || bounds.width < 40 || bounds.height < 40 {
            layer?.mask = nil
            horizontalHost.layer?.mask = nil
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let hFrac = min(0.12, max(0.015, featherWidth / max(1, bounds.height))) as NSNumber
        let hEnd = (1.0 - hFrac.doubleValue) as NSNumber
        verticalMask.frame = bounds
        verticalMask.locations = [0.0, hFrac, hEnd, 1.0]
        layer?.mask = verticalMask

        let wFrac = min(0.12, max(0.015, featherWidth / max(1, bounds.width))) as NSNumber
        let wEnd = (1.0 - wFrac.doubleValue) as NSNumber
        horizontalMask.frame = horizontalHost.bounds
        horizontalMask.locations = [0.0, wFrac, wEnd, 1.0]
        horizontalHost.layer?.mask = horizontalMask

        CATransaction.commit()
    }
}

/// Bottom-left 20×20 pt drag handle that resizes the floating Peek overlay while keeping its top-right corner anchored.
@MainActor
private final class PeekResizeHandleView: NSView {
    var onResizeDragBegan: (() -> Void)?
    var onResizeDragChanged: ((CGSize) -> Void)?
    var onResizeDragEnded: (() -> Void)?

    private var dragStartScreen: NSPoint?
    var isDarkMode: Bool = true { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartScreen = NSEvent.mouseLocation
        onResizeDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStartScreen else { return }
        let cur = NSEvent.mouseLocation
        // Dragging left increases width (+dx); dragging down increases height (+dy in AppKit screen coords)
        let deltaWidth = start.x - cur.x
        let deltaHeight = start.y - cur.y
        onResizeDragChanged?(CGSize(width: deltaWidth, height: deltaHeight))
    }

    override func mouseUp(with event: NSEvent) {
        dragStartScreen = nil
        onResizeDragEnded?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setStrokeColor((isDarkMode
            ? NSColor.white.withAlphaComponent(0.32)
            : NSColor.black.withAlphaComponent(0.28)).cgColor)
        ctx.setLineWidth(1.3)
        ctx.setLineCap(.round)

        // Two subtle diagonal grip strokes nestled into the bottom-left corner
        ctx.move(to: CGPoint(x: 6, y: 12))
        ctx.addLine(to: CGPoint(x: 12, y: 6))
        ctx.move(to: CGPoint(x: 6, y: 8))
        ctx.addLine(to: CGPoint(x: 8, y: 6))
        ctx.strokePath()
    }
}

/// Floating translucent Liquid Glass Formula Peek overlay hovering over the top-right of the lesson canvas.
/// Hosts the read-only `formulasCanvasView` with feathered blurred edges, zoom readout, `Edit` button, `×` close,
/// and a bottom-left resize grip — keeping the lesson canvas underneath visible and interactive!
@MainActor
final class FormulaPeekOverlayView: NSView {
    static let outerCornerRadius: CGFloat = 22
    static let innerInset: CGFloat = 6
    static let innerCornerRadius: CGFloat = 16 // Exact concentricity: 22 - 6 = 16 pt
    static let headerHeight: CGFloat = 36

    var onEditRequested: (() -> Void)?
    var onCloseRequested: (() -> Void)?
    var onZoomPresetSelected: ((Double) -> Void)?
    var onZoomResetRequested: (() -> Void)?
    var onResizeDragBegan: (() -> Void)?
    var onResizeDragChanged: ((CGSize) -> Void)?
    var onResizeDragEnded: (() -> Void)?

    private var glassSurfaceView: NSView!
    private let headerView = NSView()
    private let titleIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Формулы")
    private(set) var zoomButton: NSButton!
    private(set) var editButton: NSButton!
    let closeButton: NSButton = NonFocusingButton()

    private let viewportContainer = NSView()
    private let featheredContainer = FeatheredEdgeContainerView()
    private let emptyHintLabel = PassThroughLabel(labelWithString: "Пока нет формул")
    private let resizeHandle = PeekResizeHandleView()

    private var titleTrailingToZoom: NSLayoutConstraint!
    private var titleTrailingToEdit: NSLayoutConstraint!
    private var isDarkMode: Bool = true

    var canvasHostView: NSView { featheredContainer.canvasHost }

    override var acceptsFirstResponder: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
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
        let contentContainer = NSView()
        contentContainer.wantsLayer = true
        contentContainer.layer?.backgroundColor = NSColor.clear.cgColor
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.tintColor = nil
            glass.cornerRadius = Self.outerCornerRadius
            if #available(macOS 27.0, *) {
                // Keep false on large reading surface so dragging/panning never flashes the whole panel
                glass.effectIsInteractive = false
            }
            glass.contentView = contentContainer
            glass.translatesAutoresizingMaskIntoConstraints = false
            glassSurfaceView = glass
        } else {
            let vfx = NSVisualEffectView()
            vfx.material = .popover
            vfx.blendingMode = .withinWindow
            vfx.state = .active
            vfx.wantsLayer = true
            vfx.layer?.cornerRadius = Self.outerCornerRadius
            vfx.layer?.cornerCurve = .continuous
            vfx.layer?.masksToBounds = true
            vfx.translatesAutoresizingMaskIntoConstraints = false
            vfx.addSubview(contentContainer)
            NSLayoutConstraint.activate([
                contentContainer.topAnchor.constraint(equalTo: vfx.topAnchor),
                contentContainer.bottomAnchor.constraint(equalTo: vfx.bottomAnchor),
                contentContainer.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
                contentContainer.trailingAnchor.constraint(equalTo: vfx.trailingAnchor)
            ])
            glassSurfaceView = vfx
        }

        addSubview(glassSurfaceView)
        NSLayoutConstraint.activate([
            glassSurfaceView.topAnchor.constraint(equalTo: topAnchor),
            glassSurfaceView.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassSurfaceView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurfaceView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        buildHeader(in: contentContainer)
        buildViewport(in: contentContainer)
    }

    private func buildHeader(in parent: NSView) {
        headerView.wantsLayer = true
        headerView.layer?.backgroundColor = NSColor.clear.cgColor
        headerView.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(headerView)

        let iconCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        titleIconView.image = NSImage(systemSymbolName: "sum", accessibilityDescription: nil)?.withSymbolConfiguration(iconCfg)
        titleIconView.contentTintColor = .controlAccentColor
        titleIconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let zoomBtn = NonFocusingButton()
        zoomBtn.horizontalPadding = 8
        zoomBtn.title = "100%"
        zoomBtn.isBordered = false
        zoomBtn.wantsLayer = true
        zoomBtn.layer?.cornerRadius = 10
        zoomBtn.layer?.cornerCurve = .continuous
        zoomBtn.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        zoomBtn.contentTintColor = .secondaryLabelColor
        zoomBtn.toolTip = "Масштаб формул (нажмите для выбора или сброса)"
        zoomBtn.target = self
        zoomBtn.action = #selector(zoomMenuClicked(_:))
        zoomBtn.translatesAutoresizingMaskIntoConstraints = false
        zoomButton = zoomBtn

        let editBtn = NonFocusingButton()
        editBtn.horizontalPadding = 10
        editBtn.title = " Править"
        editBtn.isBordered = false
        editBtn.wantsLayer = true
        editBtn.layer?.cornerRadius = 12
        editBtn.layer?.cornerCurve = .continuous
        let editCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        editBtn.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Редактировать формулы")?.withSymbolConfiguration(editCfg)
        editBtn.imagePosition = .imageLeading
        editBtn.imageHugsTitle = true
        editBtn.font = .systemFont(ofSize: 11.5, weight: .semibold)
        editBtn.contentTintColor = .controlAccentColor
        editBtn.toolTip = "Открыть формулы в отдельном холсте для редактирования"
        editBtn.target = self
        editBtn.action = #selector(editClicked)
        editBtn.translatesAutoresizingMaskIntoConstraints = false
        editButton = editBtn

        closeButton.title = ""
        closeButton.isBordered = false
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 12
        closeButton.layer?.cornerCurve = .continuous
        let closeCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Свернуть формулы")?.withSymbolConfiguration(closeCfg)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Свернуть формулы (⌘⇧F или Esc)"
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(titleIconView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(zoomButton)
        headerView.addSubview(editButton)
        headerView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: parent.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            titleIconView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            titleIconView.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            titleIconView.widthAnchor.constraint(equalToConstant: 14),
            titleIconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: titleIconView.trailingAnchor, constant: 5),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            editButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            editButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            editButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 58),
            editButton.heightAnchor.constraint(equalToConstant: 24),

            zoomButton.trailingAnchor.constraint(equalTo: editButton.leadingAnchor, constant: -6),
            zoomButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            zoomButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            zoomButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        titleTrailingToZoom = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: zoomButton.leadingAnchor, constant: -6)
        titleTrailingToEdit = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: editButton.leadingAnchor, constant: -6)
        titleTrailingToZoom.isActive = true
    }

    private func buildViewport(in parent: NSView) {
        viewportContainer.wantsLayer = true
        viewportContainer.layer?.cornerRadius = Self.innerCornerRadius
        viewportContainer.layer?.cornerCurve = .continuous
        viewportContainer.layer?.masksToBounds = true
        viewportContainer.layer?.borderWidth = 0.75
        viewportContainer.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(viewportContainer)

        featheredContainer.translatesAutoresizingMaskIntoConstraints = false
        viewportContainer.addSubview(featheredContainer)

        emptyHintLabel.font = .systemFont(ofSize: 12, weight: .medium)
        emptyHintLabel.textColor = .secondaryLabelColor
        emptyHintLabel.alignment = .center
        emptyHintLabel.lineBreakMode = .byWordWrapping
        emptyHintLabel.maximumNumberOfLines = 2
        emptyHintLabel.isHidden = true
        emptyHintLabel.translatesAutoresizingMaskIntoConstraints = false
        viewportContainer.addSubview(emptyHintLabel)

        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.onResizeDragBegan = { [weak self] in self?.onResizeDragBegan?() }
        resizeHandle.onResizeDragChanged = { [weak self] delta in self?.onResizeDragChanged?(delta) }
        resizeHandle.onResizeDragEnded = { [weak self] in self?.onResizeDragEnded?() }
        viewportContainer.addSubview(resizeHandle)

        NSLayoutConstraint.activate([
            viewportContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            viewportContainer.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: Self.innerInset),
            viewportContainer.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -Self.innerInset),
            viewportContainer.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -Self.innerInset),

            featheredContainer.topAnchor.constraint(equalTo: viewportContainer.topAnchor),
            featheredContainer.bottomAnchor.constraint(equalTo: viewportContainer.bottomAnchor),
            featheredContainer.leadingAnchor.constraint(equalTo: viewportContainer.leadingAnchor),
            featheredContainer.trailingAnchor.constraint(equalTo: viewportContainer.trailingAnchor),

            emptyHintLabel.centerXAnchor.constraint(equalTo: viewportContainer.centerXAnchor),
            emptyHintLabel.centerYAnchor.constraint(equalTo: viewportContainer.centerYAnchor),
            emptyHintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: viewportContainer.leadingAnchor, constant: 18),
            emptyHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: viewportContainer.trailingAnchor, constant: -18),

            resizeHandle.leadingAnchor.constraint(equalTo: viewportContainer.leadingAnchor),
            resizeHandle.bottomAnchor.constraint(equalTo: viewportContainer.bottomAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 20),
            resizeHandle.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    override func layout() {
        super.layout()
        // Crisp rounded shadow path matching the outer Liquid Glass silhouette (zero rectangular artifacts!)
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: Self.outerCornerRadius,
            cornerHeight: Self.outerCornerRadius,
            transform: nil
        )
        let compact = bounds.width < 290
        zoomButton.isHidden = compact
        titleTrailingToZoom?.isActive = !compact
        titleTrailingToEdit?.isActive = compact
        featheredContainer.updateFeatherMasks()
    }

    func applyDarkMode(_ dark: Bool) {
        isDarkMode = dark
        resizeHandle.isDarkMode = dark
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        // Soft floating elevation shadow
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = dark ? 0.34 : 0.16
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -4)

        // Calibrated frosted paper veil so math ink stays 100% sharp over dense lesson ink underneath
        let veilAlpha: CGFloat = reduceTransparency ? 1.0 : (dark ? 0.84 : 0.86)
        let veilColor = dark
            ? NSColor(srgbRed: 0.110, green: 0.114, blue: 0.125, alpha: veilAlpha)
            : NSColor(srgbRed: 0.973, green: 0.973, blue: 0.965, alpha: veilAlpha)
        viewportContainer.layer?.backgroundColor = veilColor.cgColor
        viewportContainer.layer?.borderColor = (dark
            ? NSColor.white.withAlphaComponent(0.09)
            : NSColor.black.withAlphaComponent(0.07)).cgColor

        editButton.layer?.backgroundColor = NSColor.controlAccentColor
            .withAlphaComponent(dark ? 0.22 : 0.14).cgColor
        editButton.contentTintColor = .controlAccentColor

        closeButton.layer?.backgroundColor = (dark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.06)).cgColor
        closeButton.contentTintColor = .secondaryLabelColor

        zoomButton.layer?.backgroundColor = (dark
            ? NSColor.white.withAlphaComponent(0.06)
            : NSColor.black.withAlphaComponent(0.05)).cgColor

        featheredContainer.updateFeatherMasks()
    }

    func updateZoomReadout(_ zoom: Double) {
        let pct = Int(round(zoom * 100))
        zoomButton.title = "\(pct)%"
    }

    func setEmptyHintVisible(_ visible: Bool) {
        emptyHintLabel.isHidden = !visible
    }

    @objc private func editClicked() {
        onEditRequested?()
    }

    @objc private func closeClicked() {
        onCloseRequested?()
    }

    @objc private func zoomMenuClicked(_ sender: NSButton) {
        let menu = NSMenu()
        for pct in [50, 75, 100, 125, 150, 200] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(zoomPresetItemSelected(_:)), keyEquivalent: "")
            item.tag = pct
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let reset = NSMenuItem(title: "100% и центрировать", action: #selector(zoomResetItemSelected), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func zoomPresetItemSelected(_ sender: NSMenuItem) {
        onZoomPresetSelected?(Double(sender.tag))
    }

    @objc private func zoomResetItemSelected() {
        onZoomResetRequested?()
    }
}
