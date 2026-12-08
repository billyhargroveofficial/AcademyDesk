import CoreGraphics
import Foundation
import simd

// MARK: - Camera (True Infinite Double World)

public struct CanvasCamera: Codable, Equatable, Sendable {
    public var center: SIMD2<Double>
    public var zoom: Double

    public static let minZoom: Double = 0.1
    public static let maxZoom: Double = 16.0

    public init(center: SIMD2<Double> = .zero, zoom: Double = 1.0) {
        self.center = center
        self.zoom = zoom
    }

    public func screenToWorld(_ screenPt: CGPoint, viewportSize: CGSize) -> SIMD2<Double> {
        let mid = SIMD2<Double>(Double(viewportSize.width) * 0.5, Double(viewportSize.height) * 0.5)
        let p = SIMD2<Double>(Double(screenPt.x), Double(screenPt.y))
        return center + (p - mid) / zoom
    }

    public func worldToScreen(_ worldPt: SIMD2<Double>, viewportSize: CGSize) -> CGPoint {
        let mid = SIMD2<Double>(Double(viewportSize.width) * 0.5, Double(viewportSize.height) * 0.5)
        let p = (worldPt - center) * zoom + mid
        return CGPoint(x: p.x, y: p.y)
    }

    public func worldRectToScreen(_ rect: CGRect, viewportSize: CGSize) -> CGRect {
        let tl = worldToScreen(SIMD2<Double>(Double(rect.minX), Double(rect.minY)), viewportSize: viewportSize)
        return CGRect(x: tl.x, y: tl.y, width: rect.width * zoom, height: rect.height * zoom)
    }

    public func visibleWorldRect(viewportSize: CGSize) -> CGRect {
        let halfW = Double(viewportSize.width) * 0.5 / zoom
        let halfH = Double(viewportSize.height) * 0.5 / zoom
        return CGRect(
            x: center.x - halfW,
            y: center.y - halfH,
            width: halfW * 2.0,
            height: halfH * 2.0
        )
    }

    public mutating func zoomAt(screenPoint: CGPoint, viewportSize: CGSize, factor: Double) {
        let anchor = screenToWorld(screenPoint, viewportSize: viewportSize)
        let nextZoom = min(Self.maxZoom, max(Self.minZoom, zoom * factor))
        let mid = SIMD2<Double>(Double(viewportSize.width) * 0.5, Double(viewportSize.height) * 0.5)
        let cursor = SIMD2<Double>(Double(screenPoint.x), Double(screenPoint.y))
        center = anchor - (cursor - mid) / nextZoom
        zoom = nextZoom
    }
}

// MARK: - Ink Data Model

public enum InkColorID: String, Codable, CaseIterable, Sendable {
    case primary
    case blue
    case coral
    case amber
    case green
    case purple
}

public enum BrushKind: String, Codable, Equatable, Sendable {
    case pen
    case highlighter
}

public enum CanvasGridStyle: String, Codable, CaseIterable, Sendable {
    case dots
    case grid
    case blank

    public var title: String {
        switch self {
        case .dots: return "Точки"
        case .grid: return "Клетка"
        case .blank: return "Чистый лист"
        }
    }
}

public struct InkKnot: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var radius: Double
    public var corner: Bool

    public init(x: Double, y: Double, radius: Double, corner: Bool = false) {
        self.x = x
        self.y = y
        self.radius = radius
        self.corner = corner
    }

    public var simd: SIMD2<Double> { SIMD2<Double>(x, y) }
}

public struct InkStroke: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var originX: Double
    public var originY: Double
    public var knots: [InkKnot]
    public var kind: BrushKind
    public var color: InkColorID
    public var baseWidth: Double

    public init(
        id: UUID = UUID(),
        origin: SIMD2<Double>,
        knots: [InkKnot],
        kind: BrushKind = .pen,
        color: InkColorID = .primary,
        baseWidth: Double = 2.5
    ) {
        self.id = id
        self.originX = origin.x
        self.originY = origin.y
        self.knots = knots
        self.kind = kind
        self.color = color
        self.baseWidth = baseWidth
    }

    public var origin: SIMD2<Double> {
        get { SIMD2<Double>(originX, originY) }
        set { originX = newValue.x; originY = newValue.y }
    }

    public var worldBounds: CGRect {
        guard let first = knots.first else {
            return CGRect(x: originX, y: originY, width: 0, height: 0)
        }
        var minX = first.x - first.radius
        var maxX = first.x + first.radius
        var minY = first.y - first.radius
        var maxY = first.y + first.radius
        for k in knots {
            minX = min(minX, k.x - k.radius)
            maxX = max(maxX, k.x + k.radius)
            minY = min(minY, k.y - k.radius)
            maxY = max(maxY, k.y + k.radius)
        }
        return CGRect(
            x: originX + minX,
            y: originY + minY,
            width: max(0.5, maxX - minX),
            height: max(0.5, maxY - minY)
        )
    }

    public mutating func translateBy(dx: Double, dy: Double) {
        originX += dx
        originY += dy
    }
}

public struct ImageCard: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var assetFilename: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(id: UUID = UUID(), assetFilename: String, frame: CGRect) {
        self.id = id
        self.assetFilename = assetFilename
        self.x = Double(frame.origin.x)
        self.y = Double(frame.origin.y)
        self.width = Double(frame.size.width)
        self.height = Double(frame.size.height)
    }

    public var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set {
            x = Double(newValue.origin.x)
            y = Double(newValue.origin.y)
            width = Double(newValue.size.width)
            height = Double(newValue.size.height)
        }
    }
}

public struct BoardDocument: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var camera: CanvasCamera
    public var gridStyle: CanvasGridStyle
    public var images: [ImageCard]
    public var strokes: [InkStroke]

    public init(
        formatVersion: Int = 2,
        camera: CanvasCamera = CanvasCamera(),
        gridStyle: CanvasGridStyle = .dots,
        images: [ImageCard] = [],
        strokes: [InkStroke] = []
    ) {
        self.formatVersion = formatVersion
        self.camera = camera
        self.gridStyle = gridStyle
        self.images = images
        self.strokes = strokes
    }
}

// MARK: - Live Stroke Builder (Arc-Length Triangular Smoothing + Two-Scale Corner Preservation + Zero-Jump Finish)

public struct LiveStrokeSample: Sendable {
    public let screenPoint: SIMD2<Double>
    public let timestamp: Double
    public let pressure: Double
    public let isTablet: Bool

    public init(screenPoint: SIMD2<Double>, timestamp: Double, pressure: Double, isTablet: Bool) {
        self.screenPoint = screenPoint
        self.timestamp = timestamp
        self.pressure = pressure
        self.isTablet = isTablet
    }
}

public final class InkStrokeBuilder {
    private struct RawPoint {
        let pt: SIMD2<Double>
        let pressure: Double
        let arcLen: Double
    }

    private struct ResampledPoint {
        let pt: SIMD2<Double>
        let radiusWorld: Double
        let arcLen: Double
        var corner: Bool = false
    }

    private let cameraAtDown: CanvasCamera
    private let viewportSize: CGSize
    private let kind: BrushKind
    private let color: InkColorID
    private let baseWidth: Double
    private let isTabletInput: Bool

    // Tuned per-device parameters (screen pt)
    private let sampleStep: Double
    private let halfWindowSteps: Int
    private let smoothingPasses: Int
    private let shortArmLen: Double
    private let longArmLen: Double
    private let cornerThresholdDeg: Double
    private let rdpEpsilon: Double

    private var originWorld: SIMD2<Double> = .zero
    private var rawPoints: [RawPoint] = []
    private var maxDisplacementScreen: Double = 0
    private var seenPressures: [Double] = []
    private var reliablePressure: Bool = false
    private var cachedStroke: InkStroke?
    private var isDirty: Bool = true

    public init(
        camera: CanvasCamera,
        viewportSize: CGSize,
        kind: BrushKind,
        color: InkColorID,
        baseWidth: Double,
        isTablet: Bool
    ) {
        self.cameraAtDown = camera
        self.viewportSize = viewportSize
        self.kind = kind
        self.color = color
        self.baseWidth = baseWidth
        self.isTabletInput = isTablet

        if isTablet {
            self.sampleStep = 0.75
            self.halfWindowSteps = 3       // gentle stylus stabilizer preserving fine handwriting
            self.smoothingPasses = 1
            self.shortArmLen = 2.25
            self.longArmLen = 4.0
            self.cornerThresholdDeg = 70.0
            self.rdpEpsilon = 0.25
        } else {
            self.sampleStep = 1.0
            self.halfWindowSteps = 12      // 3-pass triangular ≈ C² Gaussian (σ ≈ 8.8 pt): silky mouse curves!
            self.smoothingPasses = 3
            self.shortArmLen = 5.0
            self.longArmLen = 10.0
            self.cornerThresholdDeg = 72.0
            self.rdpEpsilon = 1.45         // clean sparse knots so Catmull-Rom glides without facets/waves
        }
    }

    public func begin(_ sample: LiveStrokeSample) {
        originWorld = cameraAtDown.screenToWorld(
            CGPoint(x: sample.screenPoint.x, y: sample.screenPoint.y),
            viewportSize: viewportSize
        )
        rawPoints = [RawPoint(pt: sample.screenPoint, pressure: sample.pressure, arcLen: 0)]
        maxDisplacementScreen = 0
        updatePressureReliability(sample)
        isDirty = true
    }

    public func append(_ sample: LiveStrokeSample) {
        guard let first = rawPoints.first, let last = rawPoints.last else {
            begin(sample)
            return
        }
        let step = simd_distance(sample.screenPoint, last.pt)
        if step < 0.2 { return }

        let disp = simd_distance(sample.screenPoint, first.pt)
        if disp > maxDisplacementScreen { maxDisplacementScreen = disp }

        updatePressureReliability(sample)
        rawPoints.append(RawPoint(
            pt: sample.screenPoint,
            pressure: sample.pressure,
            arcLen: last.arcLen + step
        ))
        isDirty = true
    }

    public func previewStroke() -> InkStroke {
        if !isDirty, let cached = cachedStroke {
            return cached
        }
        let built = buildCanonicalStroke()
        cachedStroke = built
        isDirty = false
        return built
    }

    /// Returns the EXACT same canonical geometry as `previewStroke()` — ZERO snap/jump on mouseUp!
    public func finish(_ sample: LiveStrokeSample?) -> InkStroke {
        if let sample, let last = rawPoints.last {
            if simd_distance(sample.screenPoint, last.pt) >= 0.2 {
                let safePressure = seenPressures.last ?? last.pressure
                append(LiveStrokeSample(
                    screenPoint: sample.screenPoint,
                    timestamp: sample.timestamp,
                    pressure: safePressure,
                    isTablet: sample.isTablet
                ))
            }
        }
        return previewStroke()
    }

    // MARK: - Canonical Smoothing Pipeline

    private func buildCanonicalStroke() -> InkStroke {
        if maxDisplacementScreen < 0.85 || rawPoints.count <= 1 {
            let dotRadius = (kind == .highlighter ? baseWidth * 0.5 : baseWidth * 0.52)
            return InkStroke(
                origin: originWorld,
                knots: [InkKnot(x: 0, y: 0, radius: dotRadius, corner: true)],
                kind: kind,
                color: color,
                baseWidth: baseWidth
            )
        }

        // 1. Uniform arc-length resampling along raw polyline
        var samples = resampleRawPolyline()
        guard samples.count >= 2 else {
            let dotRadius = baseWidth * 0.52
            return InkStroke(
                origin: originWorld,
                knots: [InkKnot(x: 0, y: 0, radius: dotRadius, corner: true)],
                kind: kind,
                color: color,
                baseWidth: baseWidth
            )
        }

        // 2. Two-scale corner detection (adaptive arm lengths so tiny 7 / √ / loops stay crisp!)
        let totalArc = samples.last?.arcLen ?? 0
        let effShortArm = min(shortArmLen, max(1.8, totalArc * 0.12))
        let effLongArm = min(longArmLen, max(3.2, totalArc * 0.22))
        let effHalfWindow = isTabletInput
            ? halfWindowSteps
            : max(1, min(halfWindowSteps, Int(floor(totalArc / 10.0))))
        let effPasses = (totalArc < 24.0) ? 1 : smoothingPasses
        let effRdpEps = isTabletInput
            ? rdpEpsilon
            : max(0.32, min(rdpEpsilon, totalArc * 0.025))

        let cornerIndices = detectConfirmedCorners(in: samples, shortArm: effShortArm, longArm: effLongArm)
        for idx in cornerIndices {
            samples[idx].corner = true
        }

        // 3. Split by confirmed corners and apply multi-pass triangular smoothing + zero-copy index RDP
        var splitPoints: [Int] = [0]
        splitPoints.append(contentsOf: cornerIndices)
        splitPoints.append(samples.count - 1)

        var smoothedKnots: [ResampledPoint] = []
        for sIdx in 0..<(splitPoints.count - 1) {
            let start = splitPoints[sIdx]
            let end = splitPoints[sIdx + 1]
            guard end > start else { continue }
            var smoothSeg = Array(samples[start...end])
            let segArc = (smoothSeg.last?.arcLen ?? 0) - (smoothSeg.first?.arcLen ?? 0)
            let segHalf = max(1, min(effHalfWindow, Int(floor(segArc / 8.0))))
            let segPasses = (segArc < 20.0) ? 1 : effPasses
            for _ in 0..<segPasses {
                smoothSeg = smoothSegmentTriangular(smoothSeg, halfWindow: segHalf)
            }
            let segEps = isTabletInput ? effRdpEps : max(0.28, min(effRdpEps, segArc * 0.025))
            let simplified = simplifyRDP(smoothSeg, epsilon: segEps)
            if smoothedKnots.isEmpty {
                smoothedKnots.append(contentsOf: simplified)
            } else {
                smoothedKnots.append(contentsOf: simplified.dropFirst())
            }
        }

        // 4. Convert to world coordinates relative to stroke origin
        var knots: [InkKnot] = []
        knots.reserveCapacity(smoothedKnots.count)
        for sp in smoothedKnots {
            let w = cameraAtDown.screenToWorld(CGPoint(x: sp.pt.x, y: sp.pt.y), viewportSize: viewportSize)
            let local = w - originWorld
            knots.append(InkKnot(x: local.x, y: local.y, radius: sp.radiusWorld, corner: sp.corner))
        }

        return InkStroke(
            origin: originWorld,
            knots: knots,
            kind: kind,
            color: color,
            baseWidth: baseWidth
        )
    }

    private func resampleRawPolyline() -> [ResampledPoint] {
        guard let first = rawPoints.first, let last = rawPoints.last else { return [] }
        let totalLen = last.arcLen
        guard totalLen > 1e-4 else {
            return [ResampledPoint(pt: first.pt, radiusWorld: radiusFor(pressure: first.pressure), arcLen: 0, corner: true)]
        }

        let count = max(1, Int(floor(totalLen / sampleStep)))
        var out: [ResampledPoint] = []
        out.reserveCapacity(count + 2)

        var segIdx = 0
        for i in 0...count {
            let targetS = min(totalLen, Double(i) * sampleStep)
            while segIdx + 1 < rawPoints.count - 1 && rawPoints[segIdx + 1].arcLen < targetS {
                segIdx += 1
            }
            let a = rawPoints[segIdx]
            let b = rawPoints[min(segIdx + 1, rawPoints.count - 1)]
            let span = max(1e-6, b.arcLen - a.arcLen)
            let t = max(0.0, min(1.0, (targetS - a.arcLen) / span))
            let pt = a.pt + (b.pt - a.pt) * t
            let p = a.pressure + (b.pressure - a.pressure) * t
            out.append(ResampledPoint(pt: pt, radiusWorld: radiusFor(pressure: p), arcLen: targetS, corner: i == 0))
        }

        if let tail = out.last, simd_distance(tail.pt, last.pt) > 0.05 {
            out.append(ResampledPoint(pt: last.pt, radiusWorld: radiusFor(pressure: last.pressure), arcLen: totalLen, corner: true))
        } else if !out.isEmpty {
            out[out.count - 1].corner = true
        }
        return out
    }

    private func interpolateAtArcLen(_ s: Double, in samples: [ResampledPoint]) -> SIMD2<Double> {
        guard let first = samples.first, let last = samples.last else { return .zero }
        if s <= first.arcLen { return first.pt }
        if s >= last.arcLen { return last.pt }
        // Binary search by arcLen
        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1
            if samples[mid].arcLen <= s { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let span = max(1e-6, b.arcLen - a.arcLen)
        let t = (s - a.arcLen) / span
        return a.pt + (b.pt - a.pt) * t
    }

    private func turnAngleAt(_ idx: Int, armLen: Double, in samples: [ResampledPoint]) -> Double? {
        let s = samples[idx].arcLen
        guard let total = samples.last?.arcLen else { return nil }
        guard s >= armLen && (total - s) >= armLen else { return nil }
        let pPrev = interpolateAtArcLen(s - armLen, in: samples)
        let pCurr = samples[idx].pt
        let pNext = interpolateAtArcLen(s + armLen, in: samples)
        let v1 = pCurr - pPrev
        let v2 = pNext - pCurr
        let l1 = simd_length(v1)
        let l2 = simd_length(v2)
        guard l1 > 1e-4 && l2 > 1e-4 else { return nil }
        let cosA = max(-1.0, min(1.0, simd_dot(v1, v2) / (l1 * l2)))
        return acos(cosA)
    }

    private func detectConfirmedCorners(in samples: [ResampledPoint], shortArm: Double, longArm: Double) -> [Int] {
        guard samples.count >= 5 else { return [] }
        let thresholdRad = cornerThresholdDeg * Double.pi / 180.0
        var candidates: [(idx: Int, angle: Double, s: Double)] = []

        for i in 1..<(samples.count - 1) {
            guard let aShort = turnAngleAt(i, armLen: shortArm, in: samples),
                  let aLong = turnAngleAt(i, armLen: longArm, in: samples) else { continue }
            if aShort >= thresholdRad && aLong >= thresholdRad {
                candidates.append((i, min(aShort, aLong), samples[i].arcLen))
            }
        }

        // Non-maximum suppression within shortArm so each real corner keeps only its strongest vertex
        var selected: [(idx: Int, angle: Double, s: Double)] = []
        for cand in candidates {
            if let last = selected.last, (cand.s - last.s) <= shortArm {
                if cand.angle > last.angle {
                    selected[selected.count - 1] = cand
                }
            } else {
                selected.append(cand)
            }
        }
        return selected.map(\.idx)
    }

    private func smoothSegmentTriangular(_ seg: [ResampledPoint], halfWindow: Int) -> [ResampledPoint] {
        let n = seg.count
        guard n >= 3 else { return seg }
        // Clamp window half-width to 1/4 of segment length so tiny loops/digits stay crisp while arcs turn silky!
        let maxHalf = max(1, min(halfWindow, (n - 1) / 4))
        var out = seg

        for i in 1..<(n - 1) {
            // Symmetric taper near endpoints eliminates start/end hook artifacts caused by boundary clamping
            let localHalf = min(maxHalf, i, (n - 1) - i)
            var sumPt = SIMD2<Double>.zero
            var sumR = 0.0
            var sumW = 0.0
            for offset in -localHalf...localHalf {
                let w = Double(localHalf + 1 - abs(offset))
                let j = i + offset
                sumPt += seg[j].pt * w
                sumR += seg[j].radiusWorld * w
                sumW += w
            }
            out[i] = ResampledPoint(
                pt: sumPt / sumW,
                radiusWorld: sumR / sumW,
                arcLen: seg[i].arcLen,
                corner: false
            )
        }
        return out
    }

    /// Zero-copy index-range RDP that ALSO preserves stylus pressure/radius variation and closed-loop extrema!
    private func simplifyRDP(_ pts: [ResampledPoint], epsilon: Double) -> [ResampledPoint] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true

        // For closed or nearly-closed tiny loops (e.g. small 'o' / '0'), anchor the farthest point from start first
        let endDist = simd_distance(pts[0].pt, pts[pts.count - 1].pt)
        let totalSegArc = (pts.last?.arcLen ?? 0) - (pts.first?.arcLen ?? 0)
        if totalSegArc > 4.0 && endDist < totalSegArc * 0.28 {
            var farIdx = 0
            var farDist = 0.0
            for i in 1..<(pts.count - 1) {
                let d = simd_distance(pts[i].pt, pts[0].pt)
                if d > farDist { farDist = d; farIdx = i }
            }
            if farIdx > 0 && farDist > 1.2 {
                keep[farIdx] = true
                rdpIndices(pts, lo: 0, hi: farIdx, epsilon: epsilon, keep: &keep)
                rdpIndices(pts, lo: farIdx, hi: pts.count - 1, epsilon: epsilon, keep: &keep)
                var out: [ResampledPoint] = []
                out.reserveCapacity(pts.count / 2)
                for i in 0..<pts.count where keep[i] { out.append(pts[i]) }
                return out
            }
        }

        rdpIndices(pts, lo: 0, hi: pts.count - 1, epsilon: epsilon, keep: &keep)
        var out: [ResampledPoint] = []
        out.reserveCapacity(pts.count / 2)
        for i in 0..<pts.count where keep[i] { out.append(pts[i]) }
        return out
    }

    private func rdpIndices(
        _ pts: [ResampledPoint],
        lo: Int,
        hi: Int,
        epsilon: Double,
        keep: inout [Bool]
    ) {
        guard hi - lo > 1 else { return }
        let start = pts[lo].pt
        let end = pts[hi].pt
        let seg = end - start
        let segLenSq = simd_dot(seg, seg)
        let rStart = pts[lo].radiusWorld
        let rEnd = pts[hi].radiusWorld
        let sStart = pts[lo].arcLen
        let sSpan = max(1e-6, pts[hi].arcLen - sStart)

        var maxErr = 0.0
        var maxIdx = lo
        for i in (lo + 1)..<hi {
            let p = pts[i].pt
            let d: Double
            if segLenSq < 1e-9 {
                d = simd_distance(p, start)
            } else {
                let t = max(0.0, min(1.0, simd_dot(p - start, seg) / segLenSq))
                d = simd_distance(p, start + seg * t)
            }
            // Also preserve stylus pressure/width modulation along straight strokes!
            let frac = max(0.0, min(1.0, (pts[i].arcLen - sStart) / sSpan))
            let expectedR = rStart + (rEnd - rStart) * frac
            let rErr = abs(pts[i].radiusWorld - expectedR) * 3.0
            let err = max(d, rErr)
            if err > maxErr {
                maxErr = err
                maxIdx = i
            }
        }
        if maxErr > epsilon && maxIdx > lo && maxIdx < hi {
            keep[maxIdx] = true
            rdpIndices(pts, lo: lo, hi: maxIdx, epsilon: epsilon, keep: &keep)
            rdpIndices(pts, lo: maxIdx, hi: hi, epsilon: epsilon, keep: &keep)
        }
    }

    private func updatePressureReliability(_ sample: LiveStrokeSample) {
        guard sample.isTablet else { return }
        if sample.pressure > 0.02 && sample.pressure < 0.98 {
            seenPressures.append(sample.pressure)
            if !reliablePressure, let minP = seenPressures.min(), let maxP = seenPressures.max(), (maxP - minP) >= 0.025 {
                reliablePressure = true
            }
        }
    }

    private func radiusFor(pressure: Double) -> Double {
        if kind == .highlighter {
            return baseWidth * 0.5
        }
        if isTabletInput && reliablePressure {
            let clamped = min(1.0, max(0.0, pressure))
            let width = baseWidth * (0.72 + 0.56 * pow(clamped, 0.7))
            return max(0.35, width * 0.5)
        }
        // Clean uniform calligraphic pen width for mouse (zero jerky pulsing!)
        return max(0.35, baseWidth * 0.5)
    }
}

// MARK: - Centripetal Catmull-Rom + Exact Circle-Envelope Tangent-Quad Contour

public enum InkPathGeometry {
    public struct SampledPoint: Sendable {
        public let x: Double
        public let y: Double
        public let radius: Double
    }

    public static func sampleCenterline(of stroke: InkStroke, worldStep: Double = 0.65) -> [SampledPoint] {
        let knots = stroke.knots
        guard !knots.isEmpty else { return [] }
        if knots.count == 1 {
            let k = knots[0]
            return [SampledPoint(x: stroke.originX + k.x, y: stroke.originY + k.y, radius: k.radius)]
        }

        var runs: [[InkKnot]] = []
        var current: [InkKnot] = [knots[0]]
        for i in 1..<knots.count {
            current.append(knots[i])
            if knots[i].corner && i < knots.count - 1 {
                runs.append(current)
                current = [knots[i]]
            }
        }
        if current.count >= 2 || runs.isEmpty {
            runs.append(current)
        }

        var result: [SampledPoint] = []
        let ox = stroke.originX
        let oy = stroke.originY

        for run in runs {
            if run.count == 1 {
                result.append(SampledPoint(x: ox + run[0].x, y: oy + run[0].y, radius: run[0].radius))
                continue
            }
            if run.count == 2 {
                let a = run[0], b = run[1]
                let dist = hypot(b.x - a.x, b.y - a.y)
                let steps = max(1, Int(ceil(dist / max(0.2, worldStep))))
                for s in 0...steps {
                    if s == 0 && !result.isEmpty { continue }
                    let t = Double(s) / Double(steps)
                    result.append(SampledPoint(
                        x: ox + a.x + (b.x - a.x) * t,
                        y: oy + a.y + (b.y - a.y) * t,
                        radius: a.radius + (b.radius - a.radius) * t
                    ))
                }
                continue
            }

            for i in 0..<(run.count - 1) {
                let p0 = run[max(0, i - 1)]
                let p1 = run[i]
                let p2 = run[i + 1]
                let p3 = run[min(run.count - 1, i + 2)]

                let segLen = hypot(p2.x - p1.x, p2.y - p1.y)
                let steps = max(2, min(28, Int(ceil(segLen / max(0.25, worldStep)))))

                for s in 0...steps {
                    if s == 0 && !result.isEmpty { continue }
                    let t = Double(s) / Double(steps)
                    let pt = catmullRom(p0.simd, p1.simd, p2.simd, p3.simd, t: t)
                    let r = p1.radius + (p2.radius - p1.radius) * t
                    result.append(SampledPoint(x: ox + pt.x, y: oy + pt.y, radius: r))
                }
            }
        }
        return result
    }

    /// Exact circle-envelope + external-tangent-quad stroke contour (filled once with `.winding`).
    /// Completely eliminates normal-flip spikes, 180-degree pinch artifacts, and overlapping highlighter seams!
    public static func buildRibbonPath(of stroke: InkStroke, worldStep: Double = 0.65) -> CGPath {
        let pts = sampleCenterline(of: stroke, worldStep: worldStep)
        let path = CGMutablePath()
        guard let first = pts.first else { return path }

        // Add circular disk at first point
        path.addEllipse(in: CGRect(
            x: first.x - first.radius,
            y: first.y - first.radius,
            width: first.radius * 2,
            height: first.radius * 2
        ))

        guard pts.count > 1 else { return path }

        var prev = first
        for cur in pts.dropFirst() {
            let a = SIMD2<Double>(prev.x, prev.y)
            let b = SIMD2<Double>(cur.x, cur.y)
            let ra = prev.radius
            let rb = cur.radius
            let d = simd_distance(a, b)
            if d < 0.05 { continue }

            // Add disk at current point (consistent CW orientation)
            path.addEllipse(in: CGRect(
                x: cur.x - rb,
                y: cur.y - rb,
                width: rb * 2,
                height: rb * 2
            ))

            // Connect with exact external tangent quad when neither circle contains the other
            if d > max(1e-9, abs(rb - ra)) {
                let u = (b - a) / d
                let v = SIMD2<Double>(-u.y, u.x)
                let k = (rb - ra) / d
                let w = sqrt(max(0.0, 1.0 - k * k))
                let n1 = -k * u + w * v
                let n2 = -k * u - w * v
                let q0 = a + ra * n1
                let q1 = a + ra * n2
                let q2 = b + rb * n2
                let q3 = b + rb * n1
                path.move(to: CGPoint(x: q0.x, y: q0.y))
                path.addLine(to: CGPoint(x: q1.x, y: q1.y))
                path.addLine(to: CGPoint(x: q2.x, y: q2.y))
                path.addLine(to: CGPoint(x: q3.x, y: q3.y))
                path.closeSubpath()
            }
            prev = cur
        }
        return path
    }

    public static func strokeIntersectsSegment(
        _ stroke: InkStroke,
        a: SIMD2<Double>,
        b: SIMD2<Double>,
        eraserRadius: Double
    ) -> Bool {
        let bounds = stroke.worldBounds.insetBy(dx: -eraserRadius, dy: -eraserRadius)
        let segBounds = CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
        guard bounds.intersects(segBounds) else { return false }

        let pts = sampleCenterline(of: stroke, worldStep: 1.5)
        for p in pts {
            let d = distancePointToSegment(SIMD2<Double>(p.x, p.y), a: a, b: b)
            if d <= eraserRadius + p.radius {
                return true
            }
        }
        return false
    }

    public static func erasePartial(
        from stroke: InkStroke,
        a: SIMD2<Double>,
        b: SIMD2<Double>,
        eraserRadius: Double
    ) -> [InkStroke]? {
        guard strokeIntersectsSegment(stroke, a: a, b: b, eraserRadius: eraserRadius) else {
            return nil
        }
        let sampled = sampleCenterline(of: stroke, worldStep: 1.0)
        var runs: [[SampledPoint]] = []
        var cur: [SampledPoint] = []
        for p in sampled {
            let d = distancePointToSegment(SIMD2<Double>(p.x, p.y), a: a, b: b)
            if d <= eraserRadius + p.radius {
                if !cur.isEmpty {
                    runs.append(cur)
                    cur = []
                }
            } else {
                cur.append(p)
            }
        }
        if !cur.isEmpty { runs.append(cur) }

        return runs.compactMap { run -> InkStroke? in
            guard let first = run.first else { return nil }
            let origin = SIMD2<Double>(first.x, first.y)
            let knots = run.map {
                InkKnot(x: $0.x - origin.x, y: $0.y - origin.y, radius: $0.radius, corner: false)
            }
            return InkStroke(
                id: UUID(),
                origin: origin,
                knots: knots,
                kind: stroke.kind,
                color: stroke.color,
                baseWidth: stroke.baseWidth
            )
        }
    }

    private static func distancePointToSegment(_ p: SIMD2<Double>, a: SIMD2<Double>, b: SIMD2<Double>) -> Double {
        let ab = b - a
        let lenSq = simd_dot(ab, ab)
        if lenSq < 1e-9 { return simd_length(p - a) }
        let t = max(0.0, min(1.0, simd_dot(p - a, ab) / lenSq))
        let proj = a + ab * t
        return simd_length(p - proj)
    }

    private static func catmullRom(
        _ p0: SIMD2<Double>,
        _ p1: SIMD2<Double>,
        _ p2: SIMD2<Double>,
        _ p3: SIMD2<Double>,
        t: Double
    ) -> SIMD2<Double> {
        let d01 = max(1e-4, pow(simd_length(p1 - p0), 0.5))
        let d12 = max(1e-4, pow(simd_length(p2 - p1), 0.5))
        let d23 = max(1e-4, pow(simd_length(p3 - p2), 0.5))

        let t0 = 0.0
        let t1 = d01
        let t2 = t1 + d12
        let t3 = t2 + d23
        let u = t1 + t * (t2 - t1)

        let a1 = ((t1 - u) / (t1 - t0)) * p0 + ((u - t0) / (t1 - t0)) * p1
        let a2 = ((t2 - u) / (t2 - t1)) * p1 + ((u - t1) / (t2 - t1)) * p2
        let a3 = ((t3 - u) / (t3 - t2)) * p2 + ((u - t2) / (t3 - t2)) * p3

        let b1 = ((t2 - u) / (t2 - t0)) * a1 + ((u - t0) / (t2 - t0)) * a2
        let b2 = ((t3 - u) / (t3 - t1)) * a2 + ((u - t1) / (t3 - t1)) * a3

        return ((t2 - u) / (t2 - t1)) * b1 + ((u - t1) / (t2 - t1)) * b2
    }
}
