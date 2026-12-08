import AcademyDeskCore
import AppKit

/// Freeform-inspired Retina (`1×` + `2×`) custom `NSCursor` factory for every canvas tool and interaction state.
/// All cursors are cached by quantized visual parameters so `mouseMoved` / zoom never allocates or redraws unnecessarily.
@MainActor
enum CanvasCursorFactory {
    enum Spec: Hashable {
        case pen
        case highlighter(color: InkColorID, length: Int, isDark: Bool)
        case eraser(kind: EraserKind, diameter: Int, isDark: Bool)
        case lasso
        case resizeNWSE
        case resizeNESW
    }

    private static var cache: [Spec: NSCursor] = [:]

    static func clearCache() {
        cache.removeAll()
    }

    static func penCursor(color: InkColorID, penWidth: Double, zoom: Double, isDark: Bool) -> NSCursor {
        cursor(for: .pen)
    }

    static func highlighterCursor(color: InkColorID, zoom: Double, isDark: Bool) -> NSCursor {
        let zoomFactor = max(0.85, min(1.30, sqrt(max(0.1, zoom))))
        let raw = 20.0 * zoomFactor
        let evenLength = max(18, min(26, Int((raw / 2.0).rounded()) * 2))
        return cursor(for: .highlighter(color: color, length: evenLength, isDark: isDark))
    }

    static func eraserCursor(kind: EraserKind, isDark: Bool) -> NSCursor {
        // Matches exact screen-space hit diameters in InfiniteCanvasView.eraseAt (10 pt / 12 pt radius).
        let diameter = (kind == .object) ? 20 : 24
        return cursor(for: .eraser(kind: kind, diameter: diameter, isDark: isDark))
    }

    static func lassoCursor() -> NSCursor {
        cursor(for: .lasso)
    }

    static func diagonalResizeCursor(nwse: Bool) -> NSCursor {
        cursor(for: nwse ? .resizeNWSE : .resizeNESW)
    }

    static func cursor(for spec: Spec) -> NSCursor {
        if let hit = cache[spec] {
            return hit
        }
        // Keep cache bounded even across extreme zoom/color combinations.
        if cache.count > 160 {
            cache.removeAll(keepingCapacity: true)
        }
        let built = makeCursor(for: spec)
        cache[spec] = built
        return built
    }

    // MARK: - Retina Vector Rendering

    private static func makeCursor(for spec: Spec) -> NSCursor {
        switch spec {
        case .pen:
            let side: CGFloat = 32
            let tipPoint = NSPoint(x: 4, y: 28)
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawFreeformPencil(in: ctx, tipPoint: tipPoint)
            }
            return NSCursor(image: image, hotSpot: tipPoint)

        case .highlighter(let color, let length, let isDark):
            let side: CGFloat = 36
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawHighlighterNib(in: ctx, side: side, color: color, length: CGFloat(length), isDark: isDark)
            }
            return NSCursor(image: image, hotSpot: NSPoint(x: side * 0.5, y: side * 0.5))

        case .eraser(let kind, let diameter, let isDark):
            let side: CGFloat = 36
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawEraserRing(in: ctx, side: side, kind: kind, diameter: CGFloat(diameter), isDark: isDark)
            }
            return NSCursor(image: image, hotSpot: NSPoint(x: side * 0.5, y: side * 0.5))

        case .lasso:
            let side: CGFloat = 32
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawLassoCursor(in: ctx)
            }
            return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))

        case .resizeNWSE:
            let side: CGFloat = 24
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawDiagonalResize(in: ctx, side: side, nwse: true)
            }
            return NSCursor(image: image, hotSpot: NSPoint(x: side * 0.5, y: side * 0.5))

        case .resizeNESW:
            let side: CGFloat = 24
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawDiagonalResize(in: ctx, side: side, nwse: false)
            }
            return NSCursor(image: image, hotSpot: NSPoint(x: side * 0.5, y: side * 0.5))
        }
    }

    /// Produces an `NSImage` carrying both crisp `2×` Retina and `1×` bitmap representations
    /// using an explicit flipped top-left `CGContext` whose coordinates match `NSCursor.hotSpot` 1:1.
    private static func renderMultiScaleImage(size: NSSize, draw: (CGContext) -> Void) -> NSImage {
        let image = NSImage(size: size)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        for scale in [2, 1] {
            let pxW = Int(size.width) * scale
            let pxH = Int(size.height) * scale
            guard let ctx = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            // Flip to top-left origin so drawing matches NSCursor.hotSpot 1:1.
            ctx.translateBy(x: 0, y: CGFloat(pxH))
            ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.clear(CGRect(origin: .zero, size: size))
            draw(ctx)
            guard let cgImg = ctx.makeImage() else { continue }
            let rep = NSBitmapImageRep(cgImage: cgImg)
            rep.size = size
            image.addRepresentation(rep)
        }
        return image
    }

    // MARK: - Pen Pencil (Clean Monochrome Apple Freeform 45° Pencil, Exact Tip HotSpot)

    private static func drawFreeformPencil(
        in ctx: CGContext,
        tipPoint: NSPoint
    ) {
        // Coordinate system rotated -45° around tipPoint (4, 28) so +X goes UP-RIGHT along the pencil barrel.
        // Clean, crisp monochrome macOS Freeform pencil silhouette (no distracting ink-color tint!).
        let halfW: CGFloat = 2.65
        let coneEnd: CGFloat = 6.4
        let capStart: CGFloat = 19.6
        let capEnd: CGFloat = 22.8
        let tipEnd: CGFloat = 2.4

        let silhouette = CGMutablePath()
        silhouette.move(to: CGPoint(x: 0, y: 0))
        silhouette.addLine(to: CGPoint(x: coneEnd, y: -halfW))
        silhouette.addLine(to: CGPoint(x: capEnd - 1.1, y: -halfW))
        silhouette.addQuadCurve(to: CGPoint(x: capEnd, y: -halfW + 1.1), control: CGPoint(x: capEnd, y: -halfW))
        silhouette.addLine(to: CGPoint(x: capEnd, y: halfW - 1.1))
        silhouette.addQuadCurve(to: CGPoint(x: capEnd - 1.1, y: halfW), control: CGPoint(x: capEnd, y: halfW))
        silhouette.addLine(to: CGPoint(x: coneEnd, y: halfW))
        silhouette.closeSubpath()

        ctx.saveGState()
        ctx.translateBy(x: tipPoint.x, y: tipPoint.y)
        ctx.rotate(by: -.pi / 4.0)

        // 1. Soft macOS cursor shadow + crisp white outer halo (identical to native macOS cursors)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.9), blur: 1.7, color: NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
        ctx.setLineWidth(2.6)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

        // Hairline dark outer edge so the white halo stays razor-sharp on bright white paper
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(3.0)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
        ctx.setLineWidth(2.2)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        // 2. Monochrome layered Freeform pencil interior
        ctx.saveGState()
        ctx.addPath(silhouette)
        ctx.clip()

        // Clean light-gray/white sharpened cone (contrasts clearly with the dark graphite tip & barrel)
        ctx.setFillColor(NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: coneEnd + 0.4, height: halfW * 2))

        // Crisp black graphite point right at hotSpot (0, 0)
        ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: tipEnd, height: halfW * 2))

        // Solid sleek black-charcoal pencil barrel
        ctx.setFillColor(NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: coneEnd, y: -halfW, width: capEnd - coneEnd + 1, height: halfW * 2))

        // Crisp white collar line near the eraser end (signature Freeform / macOS pencil detail)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
        ctx.fill(CGRect(x: capStart - 0.6, y: -halfW, width: 1.25, height: halfW * 2))

        ctx.restoreGState()

        // 3. Crisp dark outline framing the sharpened cone cleanly
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.92).cgColor)
        ctx.setLineWidth(0.95)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        ctx.restoreGState()
    }

    // MARK: - Highlighter Nib (Freeform 45° Tilted Translucent Chisel Tip)

    private static func drawHighlighterNib(
        in ctx: CGContext,
        side: CGFloat,
        color: InkColorID,
        length: CGFloat,
        isDark: Bool
    ) {
        let center = CGPoint(x: side * 0.5, y: side * 0.5)
        let thickness = max(7.0, min(10.0, length * 0.39))
        let chiselRect = CGRect(x: -length * 0.5, y: -thickness * 0.5, width: length, height: thickness)
        let corner = thickness * 0.42

        let baseHL = InkColorPalette.nsColor(color, dark: isDark, isHighlighter: true)
        let cursorFill = baseHL.withAlphaComponent(0.58)

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: -.pi / 4.0)

        let path = CGPath(roundedRect: chiselRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        // Subtle shadow + translucent highlighter fill
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.8), blur: 1.8, color: NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(cursorFill.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Outer dark contrast stroke
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.58).cgColor)
        ctx.setLineWidth(2.1)
        ctx.strokePath()

        // Inner crisp white stroke
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(1.05)
        ctx.strokePath()

        // Precision center dot
        let dotR: CGFloat = 1.25
        let dotRect = CGRect(x: -dotR, y: -dotR, width: dotR * 2, height: dotR * 2)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.65).cgColor)
        ctx.fillEllipse(in: dotRect.insetBy(dx: -0.6, dy: -0.6))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
        ctx.fillEllipse(in: dotRect)

        ctx.restoreGState()
    }

    // MARK: - Eraser Ring (Freeform Circular Eraser)

    private static func drawEraserRing(
        in ctx: CGContext,
        side: CGFloat,
        kind: EraserKind,
        diameter: CGFloat,
        isDark: Bool
    ) {
        let center = CGPoint(x: side * 0.5, y: side * 0.5)
        let r = diameter * 0.5
        let ringRect = CGRect(x: center.x - r, y: center.y - r, width: diameter, height: diameter)

        // Subtle frosted fill
        ctx.setFillColor(
            (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.45)).cgColor
        )
        ctx.fillEllipse(in: ringRect)

        // Outer dark contrast stroke with shadow
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.8), blur: 1.8, color: NSColor.black.withAlphaComponent(0.34).cgColor)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(2.4)
        ctx.strokeEllipse(in: ringRect)
        ctx.restoreGState()

        // Crisp white ring
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.96).cgColor)
        ctx.setLineWidth(1.3)
        ctx.strokeEllipse(in: ringRect)

        if kind == .object {
            // Subtle centered "×" signaling whole-stroke object eraser
            let arm: CGFloat = 2.6
            let drawCross = { (color: NSColor, width: CGFloat) in
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(width)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: center.x - arm, y: center.y - arm))
                ctx.addLine(to: CGPoint(x: center.x + arm, y: center.y + arm))
                ctx.move(to: CGPoint(x: center.x + arm, y: center.y - arm))
                ctx.addLine(to: CGPoint(x: center.x - arm, y: center.y + arm))
                ctx.strokePath()
            }
            drawCross(NSColor.black.withAlphaComponent(0.65), 2.3)
            drawCross(NSColor.white.withAlphaComponent(0.95), 1.15)
        } else {
            // Precision center pinpoint for partial/pixel eraser
            let dotR: CGFloat = 1.3
            let dotRect = CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.65).cgColor)
            ctx.fillEllipse(in: dotRect.insetBy(dx: -0.6, dy: -0.6))
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
            ctx.fillEllipse(in: dotRect)
        }
    }

    // MARK: - Lasso / Select (Precision Crosshair + Freeform Lasso Loop Badge)

    private static func drawLassoCursor(in ctx: CGContext) {
        let hx: CGFloat = 9.0
        let hy: CGFloat = 9.0
        let arm: CGFloat = 5.5

        // 1. Precision crosshair at hotspot (9, 9) — native macOS white-haloed black crosshair
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.8), blur: 1.6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.96).cgColor)
        ctx.setLineWidth(3.0)
        ctx.move(to: CGPoint(x: hx - arm, y: hy))
        ctx.addLine(to: CGPoint(x: hx + arm, y: hy))
        ctx.move(to: CGPoint(x: hx, y: hy - arm))
        ctx.addLine(to: CGPoint(x: hx, y: hy + arm))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.96).cgColor)
        ctx.setLineWidth(1.3)
        ctx.move(to: CGPoint(x: hx - arm, y: hy))
        ctx.addLine(to: CGPoint(x: hx + arm, y: hy))
        ctx.move(to: CGPoint(x: hx, y: hy - arm))
        ctx.addLine(to: CGPoint(x: hx, y: hy + arm))
        ctx.strokePath()

        // 2. Iconic Freeform lasso loop badge at bottom-right (13..28, 13..28)
        let loopPath = CGMutablePath()
        // Oval lasso loop centered around (20.2, 18.8)
        loopPath.addEllipse(in: CGRect(x: 13.8, y: 14.0, width: 12.8, height: 9.2))
        // Small knot + curling rope tail at bottom-right of the loop
        loopPath.move(to: CGPoint(x: 21.8, y: 23.0))
        loopPath.addCurve(
            to: CGPoint(x: 20.6, y: 27.4),
            control1: CGPoint(x: 23.8, y: 24.4),
            control2: CGPoint(x: 23.4, y: 26.8)
        )
        loopPath.addQuadCurve(
            to: CGPoint(x: 18.4, y: 25.6),
            control: CGPoint(x: 18.9, y: 27.6)
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.9), blur: 1.8, color: NSColor.black.withAlphaComponent(0.36).cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(loopPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.96).cgColor)
        ctx.setLineWidth(3.1)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(loopPath)
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.96).cgColor)
        ctx.setLineWidth(1.45)
        ctx.strokePath()
    }

    // MARK: - Diagonal Image Resize Arrow (↖↘ / ↗↙)

    private static func drawDiagonalResize(in ctx: CGContext, side: CGFloat, nwse: Bool) {
        let center = CGPoint(x: side * 0.5, y: side * 0.5)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: nwse ? (.pi / 4.0) : (-.pi / 4.0))

        let arrow = CGMutablePath()
        // Horizontal double-headed arrow before 45° rotation
        let tip: CGFloat = 8.2
        let headBase: CGFloat = 3.8
        let headWing: CGFloat = 3.8
        let shaftHalf: CGFloat = 1.15

        arrow.move(to: CGPoint(x: -tip, y: 0))
        arrow.addLine(to: CGPoint(x: -headBase, y: -headWing))
        arrow.addLine(to: CGPoint(x: -headBase, y: -shaftHalf))
        arrow.addLine(to: CGPoint(x: headBase, y: -shaftHalf))
        arrow.addLine(to: CGPoint(x: headBase, y: -headWing))
        arrow.addLine(to: CGPoint(x: tip, y: 0))
        arrow.addLine(to: CGPoint(x: headBase, y: headWing))
        arrow.addLine(to: CGPoint(x: headBase, y: shaftHalf))
        arrow.addLine(to: CGPoint(x: -headBase, y: shaftHalf))
        arrow.addLine(to: CGPoint(x: -headBase, y: headWing))
        arrow.closeSubpath()

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.8), blur: 1.6, color: NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.addPath(arrow)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.96).cgColor)
        ctx.setLineWidth(2.4)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.addPath(arrow)
        ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.96).cgColor)
        ctx.fillPath()

        ctx.restoreGState()
    }
}
