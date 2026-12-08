import AcademyDeskCore
import simd
import XCTest

final class InkGeometryTests: XCTestCase {
    func testCameraZoomKeepsAnchorFixed() {
        var cam = CanvasCamera(center: SIMD2<Double>(120, -45), zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)
        let cursor = CGPoint(x: 260, y: 190)

        let before = cam.screenToWorld(cursor, viewportSize: vp)
        cam.zoomAt(screenPoint: cursor, viewportSize: vp, factor: 2.5)
        let after = cam.screenToWorld(cursor, viewportSize: vp)

        XCTAssertEqual(before.x, after.x, accuracy: 1e-6)
        XCTAssertEqual(before.y, after.y, accuracy: 1e-6)
    }

    func testSingleTapCreatesCrispDot() {
        let cam = CanvasCamera(center: .zero, zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)
        let builder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 2.5, isTablet: false)
        builder.begin(LiveStrokeSample(screenPoint: SIMD2<Double>(400, 300), timestamp: 1.0, pressure: 0.5, isTablet: false))
        let stroke = builder.finish(LiveStrokeSample(screenPoint: SIMD2<Double>(400.2, 300.1), timestamp: 1.02, pressure: 0.5, isTablet: false))

        XCTAssertEqual(stroke.knots.count, 1)
        let path = InkPathGeometry.buildRibbonPath(of: stroke)
        XCTAssertFalse(path.isEmpty)
    }

    func testPartialEraserSplitsStroke() {
        let stroke = InkStroke(
            origin: SIMD2<Double>(0, 0),
            knots: [
                InkKnot(x: 0, y: 0, radius: 1.5),
                InkKnot(x: 20, y: 0, radius: 1.5),
                InkKnot(x: 40, y: 0, radius: 1.5),
                InkKnot(x: 60, y: 0, radius: 1.5),
                InkKnot(x: 80, y: 0, radius: 1.5)
            ]
        )
        let pieces = InkPathGeometry.erasePartial(
            from: stroke,
            a: SIMD2<Double>(40, -10),
            b: SIMD2<Double>(40, 10),
            eraserRadius: 6
        )
        XCTAssertNotNil(pieces)
        XCTAssertEqual(pieces?.count, 2)
    }

    func testMouseJitterSmoothingProducesCleanSimplifiedStroke() {
        let cam = CanvasCamera(center: .zero, zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)
        let builder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 2.5, isTablet: false)
        // Simulate shaky horizontal mouse line with ±1.5pt zig-zag jitter
        var t = 1.0
        for i in 0..<40 {
            let x = 200.0 + Double(i) * 4.0
            let jitter = (i % 2 == 0) ? 1.5 : -1.5
            let sample = LiveStrokeSample(screenPoint: SIMD2<Double>(x, 300.0 + jitter), timestamp: t, pressure: 0.5, isTablet: false)
            if i == 0 { builder.begin(sample) } else { builder.append(sample) }
            t += 0.016
        }
        let stroke = builder.finish(LiveStrokeSample(screenPoint: SIMD2<Double>(360.0, 300.0), timestamp: t, pressure: 0.5, isTablet: false))
        // RDP + Laplacian smoothing should drastically reduce knot count and vertical jitter
        XCTAssertLessThan(stroke.knots.count, 15)
        let maxAbsY = stroke.knots.map { abs($0.y) }.max() ?? 99
        XCTAssertLessThan(maxAbsY, 2.2)
    }

    func testFinishMatchesPreviewExactlyWithoutJump() {
        let cam = CanvasCamera(center: .zero, zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)
        let builder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 2.5, isTablet: false)
        var t = 1.0
        for i in 0..<25 {
            let x = 100.0 + Double(i) * 3.0
            let y = 200.0 + sin(Double(i) * 0.25) * 18.0
            let s = LiveStrokeSample(screenPoint: SIMD2<Double>(x, y), timestamp: t, pressure: 0.5, isTablet: false)
            if i == 0 { builder.begin(s) } else { builder.append(s) }
            t += 0.016
        }
        let preview = builder.previewStroke()
        let finished = builder.finish(nil)
        XCTAssertEqual(preview.knots, finished.knots)
    }

    func testSharpCornerIsPreserved() {
        let cam = CanvasCamera(center: .zero, zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)
        let builder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 2.5, isTablet: false)
        var t = 1.0
        // Down-right arm then sharp 90-deg up-right arm (like bottom of √)
        for i in 0...15 {
            let pt = SIMD2<Double>(100.0 + Double(i) * 2.0, 200.0 + Double(i) * 2.0)
            let s = LiveStrokeSample(screenPoint: pt, timestamp: t, pressure: 0.5, isTablet: false)
            if i == 0 { builder.begin(s) } else { builder.append(s) }
            t += 0.016
        }
        for i in 1...15 {
            let pt = SIMD2<Double>(130.0 + Double(i) * 2.0, 230.0 - Double(i) * 2.0)
            builder.append(LiveStrokeSample(screenPoint: pt, timestamp: t, pressure: 0.5, isTablet: false))
            t += 0.016
        }
        let stroke = builder.finish(nil)
        let hasInteriorCorner = stroke.knots.dropFirst().dropLast().contains(where: \.corner)
        XCTAssertTrue(hasInteriorCorner, "Expected sharp V corner to be preserved")
    }

    func testMouseSpiralSmoothingEliminatesJitterWithoutFalseCorners() {
        let cam = CanvasCamera(center: .zero, zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)
        let builder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 2.5, isTablet: false)
        var t = 1.0
        var rawPts: [SIMD2<Double>] = []
        // Realistic hand-drawn mouse spiral with both high-freq jitter and mid-freq mouse wobble
        for i in 0...220 {
            let u = Double(i) / 220.0
            let theta = u * 4.2 * Double.pi
            let r = 35.0 + u * 110.0
            let wobble = sin(Double(i) * 0.45) * 2.2 + cos(Double(i) * 1.3) * 1.4
            let x = 400.0 + (r + wobble) * cos(theta)
            let y = 300.0 + (r + wobble) * sin(theta)
            let pt = SIMD2<Double>(x, y)
            rawPts.append(pt)
            let s = LiveStrokeSample(screenPoint: pt, timestamp: t, pressure: 0.5, isTablet: false)
            if i == 0 { builder.begin(s) } else { builder.append(s) }
            t += 0.008
        }
        let stroke = builder.finish(nil)
        // Smooth spiral should have ZERO false interior corners and sparse clean knots
        let falseCorners = stroke.knots.dropFirst().dropLast().filter(\.corner)
        XCTAssertTrue(falseCorners.isEmpty, "Mouse spiral must NOT produce false sharp corners")
        XCTAssertLessThan(stroke.knots.count, 48, "Expected clean sparse knots for smooth Catmull-Rom spiral, got \(stroke.knots.count)")
        XCTAssertGreaterThan(stroke.knots.count, 10)
    }

    func testTinyLoopAndStylusPressureArePreserved() {
        let cam = CanvasCamera(center: .zero, zoom: 1.0)
        let vp = CGSize(width: 800, height: 600)

        // 1. Tiny 6pt diameter mouse loop ('o' / '0') must NOT collapse to a flat 1D line!
        let loopBuilder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 2.0, isTablet: false)
        for i in 0...24 {
            let th = Double(i) / 24.0 * 2.0 * Double.pi
            let pt = SIMD2<Double>(300.0 + cos(th) * 3.0, 300.0 + sin(th) * 3.0)
            let s = LiveStrokeSample(screenPoint: pt, timestamp: 1.0 + Double(i) * 0.01, pressure: 0.5, isTablet: false)
            if i == 0 { loopBuilder.begin(s) } else { loopBuilder.append(s) }
        }
        let loopStroke = loopBuilder.finish(nil)
        let xs = loopStroke.knots.map(\.x)
        let ys = loopStroke.knots.map(\.y)
        let spanX = (xs.max() ?? 0) - (xs.min() ?? 0)
        let spanY = (ys.max() ?? 0) - (ys.min() ?? 0)
        XCTAssertGreaterThan(spanX, 2.5, "Tiny loop must preserve horizontal width")
        XCTAssertGreaterThan(spanY, 2.5, "Tiny loop must preserve vertical height")

        // 2. Stylus pressure modulation (0.25 -> 0.90 -> 0.25) along a straight stroke must NOT be discarded by RDP!
        let penBuilder = InkStrokeBuilder(camera: cam, viewportSize: vp, kind: .pen, color: .primary, baseWidth: 3.0, isTablet: true)
        for i in 0...30 {
            let u = Double(i) / 30.0
            let pressure = 0.25 + 0.65 * sin(u * Double.pi)
            let pt = SIMD2<Double>(100.0 + u * 60.0, 200.0)
            let s = LiveStrokeSample(screenPoint: pt, timestamp: 2.0 + Double(i) * 0.01, pressure: pressure, isTablet: true)
            if i == 0 { penBuilder.begin(s) } else { penBuilder.append(s) }
        }
        let penStroke = penBuilder.finish(nil)
        let maxR = penStroke.knots.map(\.radius).max() ?? 0
        let minR = penStroke.knots.map(\.radius).min() ?? 0
        XCTAssertGreaterThan(penStroke.knots.count, 2, "Pressure swell in middle of straight stroke must keep interior knot")
        XCTAssertGreaterThan(maxR - minR, 0.25, "Stylus pressure modulation must survive RDP simplification")
    }
}
