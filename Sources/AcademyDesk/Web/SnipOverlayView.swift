import AppKit

@MainActor
final class SnipOverlayView: NSView {
    var onComplete: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentRect: CGRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        NSCursor.crosshair.set()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            NSCursor.arrow.set()
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        startPoint = pt
        currentRect = CGRect(origin: pt, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startPoint else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let clampedX = max(0, min(bounds.width, pt.x))
        let clampedY = max(0, min(bounds.height, pt.y))
        currentRect = CGRect(
            x: min(start.x, clampedX),
            y: min(start.y, clampedY),
            width: abs(clampedX - start.x),
            height: abs(clampedY - start.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        NSCursor.arrow.set()
        let rect = currentRect.standardized
        startPoint = nil
        if rect.width >= 16 && rect.height >= 16 {
            onComplete?(rect)
        } else {
            onCancel?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Dim background outside selection
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        if currentRect.width > 1 && currentRect.height > 1 {
            ctx.addRect(bounds)
            ctx.addRect(currentRect)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        if currentRect.width > 2 && currentRect.height > 2 {
            // Selection border
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(currentRect)
            ctx.restoreGState()

            // Size pill
            let label = "\(Int(currentRect.width)) × \(Int(currentRect.height))"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let size = (label as NSString).size(withAttributes: attrs)
            let pillRect = CGRect(
                x: min(bounds.width - size.width - 18, currentRect.minX + 6),
                y: max(6, currentRect.minY - size.height - 10),
                width: size.width + 12,
                height: size.height + 6
            )
            let path = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
            NSColor.black.withAlphaComponent(0.75).setFill()
            path.fill()
            (label as NSString).draw(at: CGPoint(x: pillRect.minX + 6, y: pillRect.minY + 3), withAttributes: attrs)
        } else {
            // Instruction banner
            let hint = "Обведите фрагмент для переноса на доску (Esc — отмена)"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = (hint as NSString).size(withAttributes: attrs)
            let pillRect = CGRect(
                x: (bounds.width - size.width - 24) / 2,
                y: 16,
                width: size.width + 24,
                height: size.height + 12
            )
            let path = NSBezierPath(roundedRect: pillRect, xRadius: 8, yRadius: 8)
            NSColor.black.withAlphaComponent(0.78).setFill()
            path.fill()
            (hint as NSString).draw(at: CGPoint(x: pillRect.minX + 12, y: pillRect.minY + 6), withAttributes: attrs)
        }
    }
}
