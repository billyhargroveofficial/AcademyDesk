import AcademyDeskCore
import AppKit

/// Freeform-inspired Retina (`1×` + `2×`) custom `NSCursor` factory for every canvas tool and interaction state.
/// All cursors are cached by quantized visual parameters so `mouseMoved` / zoom never allocates or redraws unnecessarily.
@MainActor
enum CanvasCursorFactory {
    enum Spec: Hashable {
        case pen
        case highlighter(color: InkColorID, isDark: Bool)
        case eraser(kind: EraserKind)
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
        cursor(for: .highlighter(color: color, isDark: isDark))
    }

    static func eraserCursor(kind: EraserKind, isDark: Bool) -> NSCursor {
        cursor(for: .eraser(kind: kind))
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
            let tipPoint = NSPoint(x: 4, y: 4)
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawFreeformPencil(in: ctx, tipPoint: tipPoint)
            }
            return NSCursor(image: image, hotSpot: tipPoint)

        case .highlighter(let color, let isDark):
            let side: CGFloat = 32
            let tipPoint = NSPoint(x: 4, y: 4)
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawFreeformHighlighter(in: ctx, tipPoint: tipPoint, color: color, isDark: isDark)
            }
            return NSCursor(image: image, hotSpot: tipPoint)

        case .eraser(let kind):
            let side: CGFloat = 32
            let tipPoint = NSPoint(x: 5, y: 5)
            let image = renderMultiScaleImage(size: NSSize(width: side, height: side)) { ctx in
                drawFreeformEraser(in: ctx, tipPoint: tipPoint, kind: kind)
            }
            return NSCursor(image: image, hotSpot: tipPoint)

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

    // MARK: - Pen Pencil (Apple Freeform Pencil: Bottom-Right -> Top-Left Tip HotSpot ↖)

    private static func drawFreeformPencil(
        in ctx: CGContext,
        tipPoint: NSPoint
    ) {
        // Rotate +45° around top-left tipPoint (4, 4) so +X extends DOWN-RIGHT (+X, +Y in flipped coords),
        // putting the pencil body comfortably below-right of the pointer and the sharp tip right at (4, 4)!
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
        ctx.rotate(by: .pi / 4.0)

        // 1. Soft macOS cursor shadow + crisp white outer halo
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.9), blur: 1.7, color: NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
        ctx.setLineWidth(2.6)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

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

        ctx.setFillColor(NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: coneEnd + 0.4, height: halfW * 2))

        ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: tipEnd, height: halfW * 2))

        ctx.setFillColor(NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: coneEnd, y: -halfW, width: capEnd - coneEnd + 1, height: halfW * 2))

        ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
        ctx.fill(CGRect(x: capStart - 0.6, y: -halfW, width: 1.25, height: halfW * 2))

        ctx.restoreGState()

        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.92).cgColor)
        ctx.setLineWidth(0.95)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        ctx.restoreGState()
    }

    // MARK: - Highlighter (Apple Freeform Chisel Marker: Bottom-Right -> Top-Left Tip ↖)

    private static func drawFreeformHighlighter(
        in ctx: CGContext,
        tipPoint: NSPoint,
        color: InkColorID,
        isDark: Bool
    ) {
        // Same ergonomic ↖ orientation as the pencil, with a distinct broader chisel marker body & colored chisel tip!
        let halfW: CGFloat = 3.25
        let tipEnd: CGFloat = 3.4
        let shoulderEnd: CGFloat = 6.2
        let capStart: CGFloat = 19.6
        let capEnd: CGFloat = 23.2

        let baseHL = InkColorPalette.nsColor(color, dark: isDark, isHighlighter: true)
        let tipColor = baseHL.withAlphaComponent(0.95)

        let silhouette = CGMutablePath()
        // Chisel-cut tip right at (0, 0)
        silhouette.move(to: CGPoint(x: 0, y: -0.6))
        silhouette.addLine(to: CGPoint(x: 1.8, y: -2.1))
        silhouette.addLine(to: CGPoint(x: shoulderEnd, y: -halfW))
        silhouette.addLine(to: CGPoint(x: capEnd - 1.2, y: -halfW))
        silhouette.addQuadCurve(to: CGPoint(x: capEnd, y: -halfW + 1.2), control: CGPoint(x: capEnd, y: -halfW))
        silhouette.addLine(to: CGPoint(x: capEnd, y: halfW - 1.2))
        silhouette.addQuadCurve(to: CGPoint(x: capEnd - 1.2, y: halfW), control: CGPoint(x: capEnd, y: halfW))
        silhouette.addLine(to: CGPoint(x: shoulderEnd, y: halfW))
        silhouette.addLine(to: CGPoint(x: 0.6, y: 1.6))
        silhouette.closeSubpath()

        ctx.saveGState()
        ctx.translateBy(x: tipPoint.x, y: tipPoint.y)
        ctx.rotate(by: .pi / 4.0)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.9), blur: 1.7, color: NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
        ctx.setLineWidth(2.6)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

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

        ctx.saveGState()
        ctx.addPath(silhouette)
        ctx.clip()

        // Light collar shoulder
        ctx.setFillColor(NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: shoulderEnd + 0.4, height: halfW * 2))

        // Colored chisel felt tip
        ctx.setFillColor(tipColor.cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: tipEnd, height: halfW * 2))

        // Sleek dark barrel
        ctx.setFillColor(NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: shoulderEnd, y: -halfW, width: capEnd - shoulderEnd + 1, height: halfW * 2))

        // Colored accent band at the rear of the highlighter
        ctx.setFillColor(tipColor.cgColor)
        ctx.fill(CGRect(x: capStart, y: -halfW, width: 2.0, height: halfW * 2))

        ctx.restoreGState()

        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.92).cgColor)
        ctx.setLineWidth(0.95)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        ctx.restoreGState()
    }

    // MARK: - Eraser (Apple Freeform Classic Angled Block Eraser: Bottom-Right -> Top-Left ↖)

    private static func drawFreeformEraser(
        in ctx: CGContext,
        tipPoint: NSPoint,
        kind: EraserKind
    ) {
        // Classic two-tone Freeform block eraser extending down-right from top-left hotSpot (5, 5)!
        let halfW: CGFloat = 4.6
        let length: CGFloat = 17.5
        let splitX: CGFloat = 8.4
        let rect = CGRect(x: 0, y: -halfW, width: length, height: halfW * 2)
        let silhouette = CGPath(roundedRect: rect, cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)

        ctx.saveGState()
        ctx.translateBy(x: tipPoint.x, y: tipPoint.y)
        ctx.rotate(by: .pi / 4.0)

        // 1. Soft drop shadow + crisp macOS white outer outline
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.9), blur: 1.8, color: NSColor.black.withAlphaComponent(0.38).cgColor)
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
        ctx.setLineWidth(2.6)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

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

        // 2. Two-tone eraser body (crisp light rubber erasing tip + dark sleeve grip)
        ctx.saveGState()
        ctx.addPath(silhouette)
        ctx.clip()

        // Front light rubber half (touching hotSpot at x=0)
        ctx.setFillColor(NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: -halfW, width: splitX, height: halfW * 2))

        // Back dark sleeve half
        ctx.setFillColor(NSColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: splitX, y: -halfW, width: length - splitX, height: halfW * 2))

        // Subtle grip stripe on the sleeve distinguishing partial eraser cleanly without clutter
        if kind == .partial {
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
            ctx.fill(CGRect(x: splitX + 2.3, y: -halfW, width: 1.15, height: halfW * 2))
        }

        // Crisp seam between rubber and sleeve
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.9).cgColor)
        ctx.setLineWidth(0.95)
        ctx.move(to: CGPoint(x: splitX, y: -halfW))
        ctx.addLine(to: CGPoint(x: splitX, y: halfW))
        ctx.strokePath()

        ctx.restoreGState()

        // 3. Crisp dark outer border framing the light rubber half on light backgrounds
        ctx.addPath(silhouette)
        ctx.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.92).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        ctx.restoreGState()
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
