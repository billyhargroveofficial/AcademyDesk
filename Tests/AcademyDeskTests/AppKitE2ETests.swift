@testable import AcademyDesk
import AcademyDeskCore
import AppKit
import SwiftUI
import WebKit
import XCTest

@MainActor
final class AppKitE2ETests: XCTestCase {
    private static var appInitialized = false

    override func setUp() async throws {
        if !Self.appInitialized {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            Self.appInitialized = true
        }
    }

    private var testBaseDir: URL {
        ProcessInfo.processInfo.environment["ACADEMYDESK_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
    }

    private func makeTempDir(_ label: String) -> URL {
        let dir = testBaseDir.appendingPathComponent("ad-e2e-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTestWindow(size: CGSize = CGSize(width: 800, height: 640), borderless: Bool = false) -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: borderless ? [.borderless] : [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        // CRITICAL under ARC: prevent NSWindow.close() from double-releasing the window!
        win.isReleasedWhenClosed = false
        return win
    }

    private func makeTestCache() throws -> (TranslationCache, URL) {
        let dir = makeTempDir("cache")
        let cache = try TranslationCache(databaseURL: dir.appendingPathComponent("t.sqlite"))
        return (cache, dir)
    }

    private func makeTestCGImage(color: (CGFloat, CGFloat, CGFloat) = (0.12, 0.45, 0.88)) -> CGImage {
        let ctx = CGContext(
            data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92))
        ctx.fill(CGRect(x: 18, y: 38, width: 124, height: 8))
        ctx.fill(CGRect(x: 34, y: 56, width: 92, height: 6))
        return ctx.makeImage()!
    }

    private func drawStroke(on canvas: InfiniteCanvasView, in win: NSWindow, from a: NSPoint, to b: NSPoint, t: TimeInterval) {
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: a, modifierFlags: [],
            timestamp: t, windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5
        )!
        let drag = NSEvent.mouseEvent(
            with: .leftMouseDragged, location: b, modifierFlags: [],
            timestamp: t + 0.04, windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0.5
        )!
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: b, modifierFlags: [],
            timestamp: t + 0.08, windowNumber: win.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0.0
        )!
        canvas.mouseDown(with: down)
        canvas.mouseDragged(with: drag)
        canvas.mouseUp(with: up)
    }

    private func drawCurve(on canvas: InfiniteCanvasView, in win: NSWindow, points: [NSPoint], t: TimeInterval) {
        guard let first = points.first, let last = points.last, points.count >= 2 else { return }
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: first, modifierFlags: [],
            timestamp: t, windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5
        )!
        canvas.mouseDown(with: down)
        for (i, pt) in points.dropFirst().enumerated() {
            let drag = NSEvent.mouseEvent(
                with: .leftMouseDragged, location: pt, modifierFlags: [],
                timestamp: t + Double(i + 1) * 0.015, windowNumber: win.windowNumber, context: nil, eventNumber: i + 2, clickCount: 1, pressure: 0.5
            )!
            canvas.mouseDragged(with: drag)
        }
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: last, modifierFlags: [],
            timestamp: t + Double(points.count) * 0.015, windowNumber: win.windowNumber, context: nil, eventNumber: 99, clickCount: 1, pressure: 0.0
        )!
        canvas.mouseUp(with: up)
    }

    // MARK: - 1. Window Free Resize & Splitters

    func testWindowFreeResizeAndIndependentFloatingIslands() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let settings = AppSettings.makeForTesting()
        settings.academyIslandWidth = 560
        settings.calculatorIslandWidth = 380
        settings.calculatorMode = .scientific

        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        guard let win = wc.window else { XCTFail("No window"); return }
        win.layoutIfNeeded()

        win.setFrame(NSRect(x: 100, y: 100, width: 1760, height: 960), display: false)
        win.layoutIfNeeded()
        XCTAssertEqual(win.frame.width, 1760, accuracy: 2)
        XCTAssertEqual(win.frame.height, 960, accuracy: 2)
        // Verify BOTH left islands scale horizontally independently!
        XCTAssertEqual(wc.academyIslandView.frame.width, 560, accuracy: 2)
        XCTAssertEqual(wc.calculatorIslandView.frame.width, 380, accuracy: 2)
        XCTAssertNotEqual(wc.academyIslandView.frame.width, wc.calculatorIslandView.frame.width)

        // Independent horizontal resize of Calculator island must NOT change MathAcademy island width!
        wc.calculatorIslandView.onHorizontalResizeBegan?()
        wc.calculatorIslandView.onHorizontalResizeChanged?(110)
        win.layoutIfNeeded()
        XCTAssertEqual(wc.calculatorIslandView.frame.width, 490, accuracy: 2)
        XCTAssertEqual(wc.academyIslandView.frame.width, 560, accuracy: 2)

        win.setFrame(NSRect(x: 100, y: 100, width: 860, height: 580), display: false)
        win.layoutIfNeeded()
        XCTAssertEqual(win.frame.width, 860, accuracy: 2)
        XCTAssertEqual(win.frame.height, 580, accuracy: 2)

        win.close()
    }

    // MARK: - 2. Synchronous Undo/Redo Grouping, Pan & Focus Preservation

    func testCanvasDrawUndoRedoAndPanPreservesFocus() throws {
        let win = makeTestWindow(size: CGSize(width: 800, height: 600))
        defer { win.close() }

        let canvas = InfiniteCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let otherField = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        win.contentView?.addSubview(canvas)
        win.contentView?.addSubview(otherField)
        win.makeFirstResponder(otherField)

        // Pan must move camera without phantom strokes or stealing focus
        let startCenter = canvas.document.camera.center
        canvas.activeTool = .hand
        drawStroke(on: canvas, in: win, from: NSPoint(x: 200, y: 300), to: NSPoint(x: 320, y: 360), t: 1.0)
        XCTAssertNotEqual(canvas.document.camera.center, startCenter)
        XCTAssertEqual(canvas.document.strokes.count, 0)
        XCTAssertTrue(win.firstResponder === otherField || win.firstResponder === otherField.currentEditor())

        // Two synchronous strokes in the SAME run loop turn MUST undo/redo independently (2 -> 1 -> 0 -> 1 -> 2)!
        canvas.activeTool = .pen
        drawStroke(on: canvas, in: win, from: NSPoint(x: 150, y: 250), to: NSPoint(x: 280, y: 320), t: 2.0)
        drawStroke(on: canvas, in: win, from: NSPoint(x: 150, y: 350), to: NSPoint(x: 280, y: 420), t: 3.0)
        XCTAssertEqual(canvas.document.strokes.count, 2)
        let firstID = canvas.document.strokes[0].id
        let secondID = canvas.document.strokes[1].id

        canvas.undo(nil)
        XCTAssertEqual(canvas.document.strokes.count, 1)
        XCTAssertEqual(canvas.document.strokes.first?.id, firstID)

        canvas.undo(nil)
        XCTAssertEqual(canvas.document.strokes.count, 0)

        canvas.redo(nil)
        XCTAssertEqual(canvas.document.strokes.count, 1)
        XCTAssertEqual(canvas.document.strokes.first?.id, firstID)

        canvas.redo(nil)
        XCTAssertEqual(canvas.document.strokes.count, 2)
        XCTAssertEqual(canvas.document.strokes.last?.id, secondID)

        canvas.selectAll(nil)
        canvas.copy(nil)
        canvas.paste(nil)
        XCTAssertEqual(canvas.document.strokes.count, 4)

        canvas.selectAll(nil)
        canvas.delete(nil)
        XCTAssertEqual(canvas.document.strokes.count, 0)
    }

    // MARK: - 3. Formula Peek Mode (Floating Blurred Overlay: Read-Only Pan/Zoom + Lesson Pass-Through)

    func testFormulaPeekReadOnlyPanZoomAndPassThrough() throws {
        let dir = makeTempDir("formula-peek")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let vc = CanvasWorkspaceViewController(settings: AppSettings.makeForTesting(), customStore: store)
        let win = makeTestWindow(size: CGSize(width: 800, height: 640))
        defer { win.close() }
        win.contentViewController = vc
        win.layoutIfNeeded()

        // Seed Formulas with 1 stroke via Edit mode, then close back to Collapsed
        vc.enterFormulaEditMode(animated: false)
        win.layoutIfNeeded()
        drawStroke(on: vc.formulasCanvasView, in: win, from: NSPoint(x: 220, y: 260), to: NSPoint(x: 420, y: 310), t: 1.0)
        XCTAssertEqual(vc.formulasCanvasView.document.strokes.count, 1)
        XCTAssertTrue(vc.finishFormulaEditAndCollapse(animated: false))
        XCTAssertEqual(vc.formulaPresentation, .collapsed)
        XCTAssertTrue(vc.formulaPeekOverlay.isHidden)

        // Open Floating Formula Peek via toggle (same action as `∑` button & ⌘⇧F)
        win.makeFirstResponder(vc.lessonCanvasView)
        vc.openFormulaPeek(animated: false)
        win.layoutIfNeeded()

        XCTAssertEqual(vc.formulaPresentation, .peek)
        XCTAssertFalse(vc.formulaPeekOverlay.isHidden)
        XCTAssertFalse(vc.lessonCanvasView.isHidden)
        XCTAssertTrue(vc.formulasCanvasView.isReadOnlyPeek)
        XCTAssertFalse(vc.formulasCanvasView.isOpaque)
        XCTAssertTrue(vc.formulasCanvasView.superview === vc.formulaPeekOverlay.canvasHostView)
        XCTAssertTrue(win.firstResponder === vc.lessonCanvasView, "Opening Peek must not steal focus from Lesson!")

        // Left-drag inside Peek MUST pan Formulas camera ONLY, draw ZERO new strokes, and NOT erase even if Eraser tool is selected!
        vc.formulasCanvasView.activeTool = .eraser
        let peekFrameInWin = vc.formulasCanvasView.convert(vc.formulasCanvasView.bounds, to: nil)
        let p1 = NSPoint(x: peekFrameInWin.midX - 40, y: peekFrameInWin.midY)
        let p2 = NSPoint(x: peekFrameInWin.midX + 60, y: peekFrameInWin.midY - 30)
        let beforeFormulaCenter = vc.formulasCanvasView.document.camera.center
        let beforeLessonCenter = vc.lessonCanvasView.document.camera.center

        drawStroke(on: vc.formulasCanvasView, in: win, from: p1, to: p2, t: 2.0)

        XCTAssertNotEqual(vc.formulasCanvasView.document.camera.center, beforeFormulaCenter, "Left-drag in Peek must pan Formulas")
        XCTAssertEqual(vc.lessonCanvasView.document.camera.center, beforeLessonCenter, "Panning Peek must not move Lesson camera")
        XCTAssertEqual(vc.formulasCanvasView.document.strokes.count, 1, "Peek must be strictly read-only (no drawing or erasing!)")
        XCTAssertTrue(win.firstResponder === vc.lessonCanvasView, "Panning Peek must preserve Lesson focus")

        // Zoom in Peek
        vc.formulasCanvasView.setZoomPercent(125)
        XCTAssertEqual(vc.formulasCanvasView.document.camera.zoom, 1.25, accuracy: 0.01)

        // Meanwhile, drawing on Lesson outside Peek works seamlessly and Peek remains open!
        vc.lessonCanvasView.activeTool = .pen
        drawStroke(on: vc.lessonCanvasView, in: win, from: NSPoint(x: 60, y: 120), to: NSPoint(x: 200, y: 200), t: 3.0)
        XCTAssertEqual(vc.lessonCanvasView.document.strokes.count, 1)
        XCTAssertEqual(vc.formulaPresentation, .peek)

        // Click `∑` toggle again -> collapses Peek cleanly
        vc.toggleFormulaReferenceAction()
        XCTAssertEqual(vc.formulaPresentation, .collapsed)
    }

    // MARK: - 4. Edit Mode, Independent Undo/Camera, Save Failure Guard & Disk Persistence

    func testFormulaEditModeIndependentUndoSaveFailureAndPersistence() throws {
        let dir = makeTempDir("formula-edit")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let vc = CanvasWorkspaceViewController(settings: AppSettings.makeForTesting(), customStore: store)
        let win = makeTestWindow(size: CGSize(width: 800, height: 640))
        defer { win.close() }
        win.contentViewController = vc
        win.layoutIfNeeded()

        // Lesson A: zoom 150%, draw 2 strokes, undo 1
        let lessonA = vc.createNewLesson(suggestedTitle: "Урок A")
        XCTAssertNotNil(lessonA)
        vc.lessonCanvasView.setZoomPercent(150)
        drawStroke(on: vc.lessonCanvasView, in: win, from: NSPoint(x: 100, y: 200), to: NSPoint(x: 240, y: 240), t: 1.0)
        drawStroke(on: vc.lessonCanvasView, in: win, from: NSPoint(x: 100, y: 280), to: NSPoint(x: 240, y: 320), t: 2.0)
        XCTAssertEqual(vc.lessonCanvasView.document.strokes.count, 2)
        vc.lessonCanvasView.undo(nil)
        XCTAssertEqual(vc.lessonCanvasView.document.strokes.count, 1)

        // Open Peek -> zoom to 75% -> click Edit -> SAME formulasCanvasView instance & camera preserved!
        let formulasRef = vc.formulasCanvasView!
        vc.openFormulaPeek(animated: false)
        vc.formulasCanvasView.setZoomPercent(75)
        vc.enterFormulaEditMode(animated: false)
        win.layoutIfNeeded()

        XCTAssertEqual(vc.formulaPresentation, .editing)
        XCTAssertTrue(vc.formulasCanvasView === formulasRef, "Must reparent the exact same InfiniteCanvasView instance")
        XCTAssertFalse(vc.formulasCanvasView.isReadOnlyPeek)
        XCTAssertTrue(vc.formulasCanvasView.isOpaque)
        XCTAssertFalse(vc.formulasEditBanner.isHidden)
        XCTAssertTrue(vc.lessonCanvasView.isHidden)
        XCTAssertEqual(vc.formulasCanvasView.document.camera.zoom, 0.75, accuracy: 0.01)

        // Draw 2 strokes on Formulas, undo 1
        drawStroke(on: vc.formulasCanvasView, in: win, from: NSPoint(x: 140, y: 180), to: NSPoint(x: 340, y: 260), t: 3.0)
        drawStroke(on: vc.formulasCanvasView, in: win, from: NSPoint(x: 140, y: 300), to: NSPoint(x: 340, y: 380), t: 4.0)
        XCTAssertEqual(vc.formulasCanvasView.document.strokes.count, 2)
        vc.formulasCanvasView.undo(nil)
        XCTAssertEqual(vc.formulasCanvasView.document.strokes.count, 1)

        // Inject save error on Done -> MUST stay in .editing so work is never silently lost!
        vc.debugFailNextFormulaSave = true
        XCTAssertFalse(vc.finishFormulaEditAndCollapse(animated: false))
        XCTAssertEqual(vc.formulaPresentation, .editing)
        XCTAssertEqual(vc.formulasCanvasView.document.strokes.count, 1)

        // Retry Done -> saves atomically and closes cleanly back to Lesson A!
        XCTAssertTrue(vc.finishFormulaEditAndCollapse(animated: false))
        XCTAssertEqual(vc.formulaPresentation, .collapsed)
        XCTAssertTrue(vc.formulasEditBanner.isHidden)
        XCTAssertFalse(vc.lessonCanvasView.isHidden)

        // Lesson A still has 150% zoom and Redo restores its 2nd stroke!
        XCTAssertEqual(vc.lessonCanvasView.document.camera.zoom, 1.5, accuracy: 0.01)
        vc.activeCanvasView.redo(nil)
        XCTAssertEqual(vc.lessonCanvasView.document.strokes.count, 2)

        // Flush Lesson A and verify BOTH packages persisted on disk via a brand-new BoardLibraryStore!
        vc.flushAllDirtySessions()
        let freshStore = try BoardLibraryStore(rootURL: dir)
        let reloadedA = try freshStore.openDocument(at: lessonA!.url)
        let reloadedF = try freshStore.openDocument(at: vc.formulaEntry!.url)
        XCTAssertEqual(reloadedA.strokes.count, 2)
        XCTAssertEqual(reloadedA.camera.zoom, 1.5, accuracy: 0.01)
        XCTAssertEqual(reloadedF.strokes.count, 1)
        XCTAssertEqual(reloadedF.camera.zoom, 0.75, accuracy: 0.01)
    }

    // MARK: - 5. Single-Owner Huion HID Routing Between Floating Peek & Lesson Canvas

    func testHuionRoutesToExactlyOneOwner() throws {
        let dir = makeTempDir("huion-route")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let vc = CanvasWorkspaceViewController(settings: AppSettings.makeForTesting(), customStore: store)
        let win = makeTestWindow(size: CGSize(width: 800, height: 640))
        defer { win.close() }
        win.contentViewController = vc
        win.layoutIfNeeded()

        vc.openFormulaPeek(animated: false)
        win.layoutIfNeeded()

        let peekRect = vc.formulasCanvasView.convert(vc.formulasCanvasView.bounds, to: nil)
        let insidePeekStart = NSPoint(x: peekRect.midX, y: peekRect.midY)
        let insidePeekMove = NSPoint(x: peekRect.midX + 50, y: peekRect.midY - 30)
        let outsidePeekStart = NSPoint(x: 90, y: 200)
        let outsidePeekMove = NSPoint(x: 150, y: 240)
        let editBtnRect = vc.formulaPeekOverlay.editButton.convert(vc.formulaPeekOverlay.editButton.bounds, to: nil)
        let onEditBtn = NSPoint(x: editBtnRect.midX, y: editBtnRect.midY)

        func broadcast(_ snap: HuionPenSnapshot, at pt: NSPoint) {
            vc.lessonCanvasView.handleHuionSnapshot(snap, windowPoint: pt)
            vc.formulasCanvasView.handleHuionSnapshot(snap, windowPoint: pt)
        }

        // 1. Hover with lowerButton held -> NEITHER canvas pans!
        let f0 = vc.formulasCanvasView.document.camera.center
        let l0 = vc.lessonCanvasView.document.camera.center
        broadcast(HuionPenSnapshot(inRange: true, tipContact: false, lowerButton: true, upperButton: false, hasValidReport: true), at: insidePeekStart)
        broadcast(HuionPenSnapshot(inRange: true, tipContact: false, lowerButton: true, upperButton: false, hasValidReport: true), at: insidePeekMove)
        XCTAssertEqual(vc.formulasCanvasView.document.camera.center, f0)
        XCTAssertEqual(vc.lessonCanvasView.document.camera.center, l0)

        // 2. Touch with lowerButton INSIDE Peek -> ONLY Formulas pans, Lesson stays completely fixed!
        broadcast(HuionPenSnapshot(inRange: true, tipContact: true, lowerButton: true, upperButton: false, hasValidReport: true), at: insidePeekStart)
        broadcast(HuionPenSnapshot(inRange: true, tipContact: true, lowerButton: true, upperButton: false, hasValidReport: true), at: insidePeekMove)
        broadcast(HuionPenSnapshot(inRange: true, tipContact: false, lowerButton: false, upperButton: false, hasValidReport: true), at: insidePeekMove)
        XCTAssertNotEqual(vc.formulasCanvasView.document.camera.center, f0, "Peek must pan when Huion touches inside Peek")
        XCTAssertEqual(vc.lessonCanvasView.document.camera.center, l0, "Lesson underneath Peek MUST NOT pan!")

        // 3. Touch with lowerButton OUTSIDE Peek -> ONLY Lesson pans, Formulas stays fixed!
        let f1 = vc.formulasCanvasView.document.camera.center
        broadcast(HuionPenSnapshot(inRange: true, tipContact: true, lowerButton: true, upperButton: false, hasValidReport: true), at: outsidePeekStart)
        broadcast(HuionPenSnapshot(inRange: true, tipContact: true, lowerButton: true, upperButton: false, hasValidReport: true), at: outsidePeekMove)
        broadcast(HuionPenSnapshot(inRange: true, tipContact: false, lowerButton: false, upperButton: false, hasValidReport: true), at: outsidePeekMove)
        XCTAssertEqual(vc.formulasCanvasView.document.camera.center, f1, "Peek must not move when Huion touches Lesson")
        XCTAssertNotEqual(vc.lessonCanvasView.document.camera.center, l0, "Lesson must pan when Huion touches outside Peek")

        // 4. Touch over Edit button -> NEITHER canvas pans!
        let l1 = vc.lessonCanvasView.document.camera.center
        broadcast(HuionPenSnapshot(inRange: true, tipContact: true, lowerButton: true, upperButton: false, hasValidReport: true), at: onEditBtn)
        broadcast(HuionPenSnapshot(inRange: true, tipContact: true, lowerButton: true, upperButton: false, hasValidReport: true), at: NSPoint(x: onEditBtn.x + 30, y: onEditBtn.y))
        broadcast(HuionPenSnapshot(inRange: true, tipContact: false, lowerButton: false, upperButton: false, hasValidReport: true), at: onEditBtn)
        XCTAssertEqual(vc.formulasCanvasView.document.camera.center, f1)
        XCTAssertEqual(vc.lessonCanvasView.document.camera.center, l1)
    }

    // MARK: - 6. Snip-to-Board Targeting Across Mode & Lesson Switches

    func testSnipTargetingAcrossEditAndLessonSwitches() throws {
        let dir = makeTempDir("snip-target")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let vc = CanvasWorkspaceViewController(settings: AppSettings.makeForTesting(), customStore: store)
        let win = makeTestWindow(size: CGSize(width: 800, height: 640))
        defer { win.close() }
        win.contentViewController = vc
        win.layoutIfNeeded()

        let lessonA = vc.createNewLesson(suggestedTitle: "Урок A")!

        // Case 1: Start Snip while in Formula Edit mode -> exit to Collapsed -> complete Snip -> lands on Formulas!
        vc.enterFormulaEditMode(animated: false)
        let formulaTarget = vc.captureSnipTarget()
        XCTAssertTrue(vc.finishFormulaEditAndCollapse(animated: false))
        vc.insertSnippedImage(makeTestCGImage(), logicalSize: CGSize(width: 160, height: 90), into: formulaTarget)
        XCTAssertEqual(vc.formulasCanvasView.document.images.count, 1)
        XCTAssertEqual(vc.lessonCanvasView.document.images.count, 0)

        // Case 2: Start Snip on Lesson A while Formula Peek is open -> switch to Lesson B before completion -> lands on Lesson A on disk!
        vc.openFormulaPeek(animated: false)
        let lessonATarget = vc.captureSnipTarget()
        XCTAssertEqual(lessonATarget?.boardID, lessonA.id)
        XCTAssertEqual(lessonATarget?.isFormulas, false)
        _ = vc.createNewLesson(suggestedTitle: "Урок B")
        vc.insertSnippedImage(makeTestCGImage(), logicalSize: CGSize(width: 160, height: 90), into: lessonATarget)

        XCTAssertEqual(vc.lessonCanvasView.document.images.count, 0, "Lesson B must stay clean")
        let reloadedA = try store.openDocument(at: lessonA.url)
        XCTAssertEqual(reloadedA.images.count, 1, "Delayed Snip must land on Lesson A even after switching to Lesson B!")
    }

    // MARK: - 7. MathAcademy Tabs & Calculator Tests

    func testMathAcademyTabsLifecycle() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let tabsVC = AcademyTabsViewController(settings: AppSettings.makeForTesting(), cache: cache)
        _ = tabsVC.view
        XCTAssertEqual(tabsVC.tabs.count, 1)
        XCTAssertEqual(tabsVC.selectedIndex, 0)

        tabsVC.openNewTab(url: URL(string: "https://mathacademy.com/learn")!, select: true)
        XCTAssertEqual(tabsVC.tabs.count, 2)
        XCTAssertEqual(tabsVC.selectedIndex, 1)

        tabsVC.selectPreviousTab()
        XCTAssertEqual(tabsVC.selectedIndex, 0)

        tabsVC.closeTab(at: 1)
        XCTAssertEqual(tabsVC.tabs.count, 1)
        XCTAssertEqual(tabsVC.selectedIndex, 0)

        // Regression for Finder error -50: about:blank & MathAcademy URLs must NEVER be handed to NSWorkspace.shared.open!
        XCTAssertFalse(AcademyWebViewController.isExternalWebURL(URL(string: "about:blank")!))
        XCTAssertFalse(AcademyWebViewController.isExternalWebURL(URL(string: "https://mathacademy.com/topics/331")!))
        XCTAssertTrue(AcademyWebViewController.isExternalWebURL(URL(string: "https://discord.com/invite/math")!))
    }

    func testCalculatorViewModelFlow() {
        let vm = CalculatorViewModel()
        vm.expression = "1/2 + 1/3"
        if case .value(let val) = vm.evalResult {
            XCTAssertEqual(val.fractionString, "5/6")
        } else {
            XCTFail("Expected 5/6")
        }
        vm.commit()
        XCTAssertEqual(vm.history.count, 1)
        XCTAssertEqual(vm.lastAns?.fractionString, "5/6")

        vm.memoryAdd()
        XCTAssertEqual(vm.memory?.fractionString, "5/6")
        vm.clear()
        vm.memoryRecall()
        XCTAssertEqual(vm.expression, "5/6")
    }

    // MARK: - 8. P0/P1 Regressions: Hit-Testing, Live Popover Anchor, Right-Pinned Tab, Left/Right Calculator & Strict Save

    func testHitTestingTopPillsAndToolDockButtons() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        guard let win = wc.window, let contentView = win.contentView else {
            XCTFail("Missing workspace window")
            return
        }
        defer { win.close() }
        win.setFrame(NSRect(x: 80, y: 80, width: 1320, height: 840), display: true)
        win.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()

        func hitCenter(of target: NSView) -> NSView? {
            if let themeFrame = contentView.superview {
                let ptInTheme = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: themeFrame)
                return themeFrame.hitTest(ptInTheme)
            }
            let ptInContent = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: contentView)
            return contentView.hitTest(ptInContent)
        }

        // P0 #1: Top-right ∑ and Zoom buttons must NOT be intercepted by top window drag strip
        let formulasHit = hitCenter(of: wc.boardVC.formulasToggleButton)
        XCTAssertTrue(formulasHit === wc.boardVC.formulasToggleButton || formulasHit?.isDescendant(of: wc.boardVC.formulasToggleButton) == true,
                      "∑ button must receive clicks directly, got: \(String(describing: formulasHit))")

        let zoomHit = hitCenter(of: wc.boardVC.zoomMenuButton)
        XCTAssertTrue(zoomHit === wc.boardVC.zoomMenuButton || zoomHit?.isDescendant(of: wc.boardVC.zoomMenuButton) == true,
                      "Zoom menu button must receive clicks directly, got: \(String(describing: zoomHit))")

        // P0 #2: Tool Dock buttons (pen, eraser, hand, undo) must NOT be intercepted by highlightCircle
        for tool in [CanvasTool.pen, .highlighter, .eraser, .select, .hand] {
            guard let btn = wc.boardVC.dockButton(for: tool) else {
                XCTFail("Missing dock button for \(tool)")
                continue
            }
            let hit = hitCenter(of: btn)
            XCTAssertTrue(hit === btn || hit?.isDescendant(of: btn) == true,
                          "Dock button \(tool) center click swallowed by: \(String(describing: hit))")
        }

        // Edit Mode: Готово button must receive clicks AND banner must not overlap top-left nav pill even at 820pt!
        wc.boardVC.enterFormulaEditMode(animated: false)
        win.setFrame(NSRect(x: 80, y: 80, width: 820, height: 680), display: true)
        win.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()

        let doneHit = hitCenter(of: wc.boardVC.editDoneButton)
        XCTAssertTrue(doneHit === wc.boardVC.editDoneButton || doneHit?.isDescendant(of: wc.boardVC.editDoneButton) == true,
                      "Готово button must receive clicks directly, got: \(String(describing: doneHit))")

        let leftPillFrame = wc.topLeftGlassPill.convert(wc.topLeftGlassPill.bounds, to: contentView)
        let bannerFrame = wc.boardVC.formulasEditBanner.convert(wc.boardVC.formulasEditBanner.bounds, to: contentView)
        XCTAssertGreaterThanOrEqual(bannerFrame.minX, leftPillFrame.maxX + 6.0,
                                    "Edit banner (\(bannerFrame)) must NEVER overlap left nav capsule (\(leftPillFrame)) at 820pt!")
        XCTAssertTrue(wc.boardVC.finishFormulaEditAndCollapse(animated: false))

        // Cursor hit-test guard: canvas must show crosshair ONLY on open canvas, NEVER over islands or top capsules!
        win.setFrame(NSRect(x: 80, y: 80, width: 1320, height: 840), display: true)
        win.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()
        let openCanvasPt = NSPoint(x: 920, y: 420)
        XCTAssertTrue(wc.boardVC.lessonCanvasView.isPointerDirectlyOverSelf(windowPoint: openCanvasPt),
                      "Open canvas point must claim canvas cursor")
        let overAcademyPt = wc.academyIslandView.convert(NSPoint(x: 120, y: 200), to: nil)
        XCTAssertFalse(wc.boardVC.lessonCanvasView.isPointerDirectlyOverSelf(windowPoint: overAcademyPt),
                       "Canvas must NEVER steal cursor over MathAcademy island!")
        let overTopToolsPt = wc.topToolsGlassPill.convert(NSPoint(x: 30, y: 15), to: nil)
        XCTAssertFalse(wc.boardVC.lessonCanvasView.isPointerDirectlyOverSelf(windowPoint: overTopToolsPt),
                       "Canvas must NEVER steal cursor over top glass capsules!")
        let overDockPt = wc.boardVC.dockContainerView.convert(NSPoint(x: 40, y: 20), to: nil)
        XCTAssertFalse(wc.boardVC.lessonCanvasView.isPointerDirectlyOverSelf(windowPoint: overDockPt),
                       "Canvas must NEVER steal cursor over bottom Tool Dock!")
    }

    func testPopoverAnchorsDirectlyAboveDockButton() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        guard let win = wc.window, let contentView = win.contentView else {
            XCTFail("Missing workspace window")
            return
        }
        defer {
            wc.boardVC.activePopover?.close()
            win.close()
        }
        win.setFrame(NSRect(x: 120, y: 120, width: 1280, height: 820), display: true)
        win.orderFront(nil)
        win.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()

        // Ensure Pen is active, then click Pen again to open PenOptionsPopover
        wc.boardVC.lessonCanvasView.activeTool = .pen
        guard let penBtn = wc.boardVC.dockButton(for: .pen) else {
            XCTFail("Missing pen button")
            return
        }
        penBtn.performClick(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))

        guard let pop = wc.boardVC.activePopover, pop.isShown,
              let popWin = pop.contentViewController?.view.window else {
            XCTFail("Pen popover did not open")
            return
        }

        let penInWindow = penBtn.convert(penBtn.bounds, to: nil)
        let penOnScreen = win.convertToScreen(penInWindow)
        let popFrame = popWin.frame

        // Popover bottom edge should sit right above the pen button (within 40pt including arrow/shadow), NOT 140pt higher!
        let verticalGap = popFrame.minY - penOnScreen.maxY
        let horizontalDelta = abs(popFrame.midX - penOnScreen.midX)
        print("[PopoverAnchorCheck] penOnScreen=\(penOnScreen) popFrame=\(popFrame) verticalGap=\(verticalGap) horizontalDelta=\(horizontalDelta)")
        XCTAssertLessThan(verticalGap, 45.0,
                          "Popover floated too far above Pen button! gap=\(verticalGap)pt (pen=\(penOnScreen), pop=\(popFrame))")
        XCTAssertGreaterThan(verticalGap, -20.0,
                             "Popover overlapped Pen button downward! gap=\(verticalGap)pt")
        XCTAssertLessThan(horizontalDelta, 120.0,
                          "Popover drifted horizontally away from Pen button! delta=\(horizontalDelta)pt")
    }

    func testRightPinnedReferenceTabZeroReloadAndFormulaPeekCoexistence() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        guard let win = wc.window, let contentView = win.contentView else {
            XCTFail("Missing workspace window")
            return
        }
        defer { win.close() }
        win.setFrame(NSRect(x: 40, y: 40, width: 1460, height: 880), display: true)
        win.layoutIfNeeded()

        // Open a 2nd reference tab in left MathAcademy island
        wc.academyTabsVC.openNewTab(url: URL(string: "https://mathacademy.com/topics/331")!, select: true)
        XCTAssertEqual(wc.academyTabsVC.tabs.count, 2)
        let refTab = wc.academyTabsVC.tabs[1]
        let refWebView = refTab.webView!

        // Pin tab #2 to Right Floating Reference Island -> ZERO reload (exact same controller & WKWebView!)
        let firstTab = wc.academyTabsVC.tabs[0]
        let firstWebView = firstTab.webView!
        wc.pinTabToRight(refTab, animated: false)
        contentView.layoutSubtreeIfNeeded()

        XCTAssertFalse(wc.rightReferenceIslandView.isHidden)
        XCTAssertEqual(wc.academyTabsVC.tabs.count, 1)
        XCTAssertTrue(wc.pinnedReferenceVC.pinnedTab === refTab, "Pinned reference tab must reuse the exact live controller")
        XCTAssertTrue(wc.pinnedReferenceVC.pinnedTab?.webView === refWebView, "Pinned reference tab must NOT reload WKWebView")

        // P0 Regression: Swapping when 1 tab is left and 1 tab is pinned right must cleanly swap BOTH without reload!
        wc.pinTabToRight(firstTab, animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertTrue(wc.pinnedReferenceVC.pinnedTab === firstTab)
        XCTAssertTrue(wc.pinnedReferenceVC.pinnedTab?.webView === firstWebView)
        XCTAssertEqual(wc.academyTabsVC.tabs.count, 1)
        XCTAssertTrue(wc.academyTabsVC.tabs[0] === refTab)
        XCTAssertTrue(wc.academyTabsVC.tabs[0].webView === refWebView)
        // Swap back
        wc.pinTabToRight(refTab, animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertTrue(wc.pinnedReferenceVC.pinnedTab === refTab)

        // Opening Formula Peek temporarily yields the right slot, and collapsing restores it!
        wc.boardVC.openFormulaPeek(animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertTrue(wc.rightReferenceIslandView.isHidden, "Right pinned island should yield cleanly while Formula Peek is open")

        wc.boardVC.collapseFormulaPeek(animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertFalse(wc.rightReferenceIslandView.isHidden, "Right pinned island should reappear automatically when Formula Peek closes")

        // Unpin back to Left tab strip -> STILL exact same live WKWebView!
        wc.unpinRightTabToLeft(animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertTrue(wc.rightReferenceIslandView.isHidden)
        XCTAssertEqual(wc.academyTabsVC.tabs.count, 2)
        XCTAssertTrue(wc.academyTabsVC.tabs.contains(where: { $0 === refTab }))
        XCTAssertTrue(wc.academyTabsVC.tabs.contains(where: { $0.webView === refWebView }))
    }

    func testAIAssistantRightIslandAndVerticalSplitWithReferenceTab() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        guard let win = wc.window, let contentView = win.contentView else {
            XCTFail("Missing workspace window")
            return
        }
        defer { win.close() }
        win.setFrame(NSRect(x: -5000, y: -5000, width: 1460, height: 880), display: true)
        win.layoutIfNeeded()

        // 1. AI Assistant alone occupies full right height
        wc.setAIAssistantOpen(true, provider: .chatgpt, animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertFalse(wc.aiAssistantIslandView.isHidden)
        XCTAssertEqual(wc.aiAssistantVC.currentProvider, .chatgpt)
        let chatgptWV = wc.aiAssistantVC.activeWebView
        XCTAssertNotNil(chatgptWV)
        XCTAssertEqual(chatgptWV?.customUserAgent, AIAssistantViewController.safariUserAgent)
        XCTAssertGreaterThan(wc.aiAssistantIslandView.frame.height, 700, "Solo AI island should occupy full right height")

        // Switch ChatGPT <-> Gemini with zero reload
        wc.aiAssistantVC.selectProvider(.gemini, animated: false)
        let geminiWV = wc.aiAssistantVC.activeWebView
        XCTAssertNotNil(geminiWV)
        XCTAssertFalse(geminiWV === chatgptWV)
        wc.aiAssistantVC.selectProvider(.chatgpt, animated: false)
        XCTAssertTrue(wc.aiAssistantVC.activeWebView === chatgptWV, "Switching back to ChatGPT must reuse exact live WKWebView")

        // 2. Pin a Reference Tab while AI is open -> Vertical Split (Reference TOP, AI BOTTOM!)
        wc.academyTabsVC.openNewTab(url: nil, select: true)
        wc.pinTabToRight(wc.academyTabsVC.tabs[1], animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertFalse(wc.rightReferenceIslandView.isHidden)
        XCTAssertFalse(wc.aiAssistantIslandView.isHidden)
        XCTAssertGreaterThan(wc.rightReferenceIslandView.frame.minY, wc.aiAssistantIslandView.frame.maxY - 1,
                             "Reference Tab must sit cleanly ABOVE AI island in vertical split")
        XCTAssertEqual(wc.rightReferenceIslandView.frame.minY - wc.aiAssistantIslandView.frame.maxY, 10.0, accuracy: 2.0)

        // Close AI -> Reference Tab expands back to full right height
        wc.setAIAssistantOpen(false, animated: false)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertTrue(wc.aiAssistantIslandView.isHidden)
        XCTAssertGreaterThan(wc.rightReferenceIslandView.frame.height, 700)
    }

    func testCalculatorLeftRightDockAndMiddleCorridorClamping() throws {
        let (cache, dir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: dir) }

        let settings = AppSettings.makeForTesting()
        settings.calculatorMode = .scientific
        settings.academyIslandWidth = 540
        settings.referenceIslandWidth = 480
        settings.calculatorIslandWidth = 460
        settings.calculatorDockSide = .left

        let wc = WorkspaceWindowController(settings: settings, cache: cache)
        guard let win = wc.window, let contentView = win.contentView else {
            XCTFail("Missing workspace window")
            return
        }
        defer { win.close() }
        win.setFrame(NSRect(x: 40, y: 40, width: 1460, height: 880), display: true)
        win.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()

        // Dock Calculator to Bottom-Right
        wc.setCalculatorDockSide(.right)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertEqual(settings.calculatorDockSide, .right)
        XCTAssertEqual(wc.calculatorIslandView.resizeEdge, .left)
        XCTAssertGreaterThan(wc.calculatorIslandView.frame.minX, contentView.bounds.midX, "Right-docked Calculator must live on the right half")

        // Pin a right reference tab so BOTH left + right + bottom-right coexist
        wc.academyTabsVC.openNewTab(url: URL(string: "https://mathacademy.com/topics/331")!, select: true)
        wc.pinTabToRight(wc.academyTabsVC.tabs[1])
        contentView.layoutSubtreeIfNeeded()

        // Narrow the window hard -> middle canvas corridor must remain >= 260pt AND wide preferred widths in settings must NOT be destroyed!
        win.setFrame(NSRect(x: 40, y: 40, width: 920, height: 740), display: true)
        win.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()

        let leftRightEdge = wc.academyIslandView.frame.maxX
        let rightLeftEdge = min(wc.rightReferenceIslandView.frame.minX, wc.calculatorIslandView.frame.minX)
        let corridor = rightLeftEdge - leftRightEdge
        XCTAssertGreaterThanOrEqual(corridor, 255.0, "Middle canvas corridor must stay usable (>= 260pt), got \(corridor)")
        XCTAssertEqual(settings.academyIslandWidth, 540, accuracy: 0.5, "Narrowing window must preserve user's preferred wide academy width")
        XCTAssertEqual(settings.referenceIslandWidth, 480, accuracy: 0.5, "Narrowing window must preserve user's preferred wide reference width")

        // Move Calculator back to Bottom-Left
        wc.setCalculatorDockSide(.left)
        contentView.layoutSubtreeIfNeeded()
        XCTAssertEqual(settings.calculatorDockSide, .left)
        XCTAssertEqual(wc.calculatorIslandView.resizeEdge, .right)
        XCTAssertLessThan(wc.calculatorIslandView.frame.maxX, contentView.bounds.midX)
    }

    func testCorruptBoardProtectionAndStrictSaveBlocking() throws {
        let dir = makeTempDir("strict-save")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let lessonA = try store.createLesson(title: "Урок A")
        let lessonB = try store.createLesson(title: "Урок B")

        let settings = AppSettings.makeForTesting()
        let vc = CanvasWorkspaceViewController(settings: settings, customStore: store)
        let win = makeTestWindow(size: CGSize(width: 900, height: 680))
        defer { win.close() }
        win.contentViewController = vc
        win.layoutIfNeeded()

        vc.openEntry(lessonA)
        drawCurve(on: vc.lessonCanvasView, in: win, points: [
            NSPoint(x: 150, y: 200), NSPoint(x: 240, y: 240), NSPoint(x: 320, y: 210)
        ], t: 1.0)
        XCTAssertEqual(vc.lessonCanvasView.document.strokes.count, 1)

        // Simulate disk failure on next lesson save: switching to Lesson B must be BLOCKED (keeping Lesson A & its strokes!)
        vc.debugFailNextLessonSave = true
        vc.openEntry(lessonB)
        XCTAssertEqual(vc.activeLessonEntry?.id, lessonA.id, "Failed flush must block switching away from dirty Lesson A")
        XCTAssertEqual(vc.lessonCanvasView.document.strokes.count, 1)

        // Next switch succeeds cleanly once disk failure is cleared
        vc.openEntry(lessonB)
        XCTAssertEqual(vc.activeLessonEntry?.id, lessonB.id)
    }

    // MARK: - 9. Retina Visual Snapshots (Dark & Light: Calculator, Library, Popovers, 3-Island Workspace, Narrow 820pt Edit)

    func testRenderVisualSnapshotsDarkAndLight() throws {
        let outDir = testBaseDir.appendingPathComponent("academydesk-visual-v6", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func snapshot(_ view: NSView, appearance: NSAppearance.Name, size: CGSize, name: String) throws {
            let win = makeTestWindow(size: size, borderless: true)
            defer { win.close() }
            let appAppearance = NSAppearance(named: appearance)
            NSApp.appearance = appAppearance
            win.appearance = appAppearance
            win.backgroundColor = (appearance == .darkAqua)
                ? NSColor(srgbRed: 0.145, green: 0.149, blue: 0.161, alpha: 1)
                : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1)
            let container = NSView(frame: NSRect(origin: .zero, size: size))
            container.wantsLayer = true
            container.layer?.backgroundColor = win.backgroundColor.cgColor
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
            win.contentView = container
            container.layoutSubtreeIfNeeded()
            guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else {
                XCTFail("Failed bitmap rep for \(name)")
                return
            }
            container.cacheDisplay(in: container.bounds, to: rep)
            let png = rep.representation(using: .png, properties: [:])
            XCTAssertNotNil(png)
            try png?.write(to: outDir.appendingPathComponent("\(name).png"))
        }

        // 1. Seamless Scientific Calculator inside Liquid Glass (Dark & Light, including tight 250pt height!)
        let calcVM = CalculatorViewModel()
        calcVM.expression = "1/2 + 1/3"
        let settings = AppSettings.makeForTesting()
        settings.calculatorMode = .scientific

        settings.isDarkMode = true
        try snapshot(NSHostingView(rootView: CalculatorPanelView(vm: calcVM, settings: settings, onSetMode: { _ in }, onToggleDockSide: {})), appearance: .darkAqua, size: CGSize(width: 430, height: 250), name: "calc_compact_dark")
        settings.isDarkMode = false
        try snapshot(NSHostingView(rootView: CalculatorPanelView(vm: calcVM, settings: settings, onSetMode: { _ in }, onToggleDockSide: {})), appearance: .aqua, size: CGSize(width: 430, height: 250), name: "calc_compact_light")

        // 2. Tool Popovers (Pen with high-contrast checkmark + Eraser)
        let penPop = NSHostingView(rootView: PenOptionsPopoverView(
            isHighlighter: false,
            isDarkMode: true,
            selectedWidth: 2.5,
            selectedColor: .primary,
            onSelectWidth: { _ in },
            onSelectColor: { _ in }
        ))
        try snapshot(penPop, appearance: .darkAqua, size: CGSize(width: 244, height: 150), name: "popover_pen_dark")

        let eraserPop = NSHostingView(rootView: EraserOptionsPopoverView(
            selectedKind: .object,
            onSelectKind: { _ in }
        ))
        try snapshot(eraserPop, appearance: .darkAqua, size: CGSize(width: 210, height: 120), name: "popover_eraser_dark")

        // 3. Full Floating Liquid Glass Workspace: Left Calc + Formula Peek (Dark & Light)
        let (wsCache, wsCacheDir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: wsCacheDir) }
        let wsSettings = AppSettings.makeForTesting()
        wsSettings.isDarkMode = true
        wsSettings.calculatorMode = .scientific
        wsSettings.calculatorDockSide = .left
        wsSettings.academyIslandWidth = 480
        wsSettings.calculatorIslandWidth = 420
        wsSettings.referenceIslandWidth = 420

        let wc = WorkspaceWindowController(settings: wsSettings, cache: wsCache)
        if let wsWin = wc.window, let contentView = wsWin.contentView {
            defer { wsWin.close() }
            wsWin.setFrame(NSRect(x: 0, y: 0, width: 1420, height: 860), display: false)
            wc.boardVC.openFormulaPeek(animated: false)
            wsWin.layoutIfNeeded()
            contentView.layoutSubtreeIfNeeded()

            NSApp.appearance = NSAppearance(named: .darkAqua)
            wc.applyWholeWindowDarkMode(true, syncWebView: false)
            contentView.layoutSubtreeIfNeeded()
            if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                contentView.cacheDisplay(in: contentView.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("workspace_left_calc_dark.png"))
            }

            NSApp.appearance = NSAppearance(named: .aqua)
            wc.applyWholeWindowDarkMode(false, syncWebView: false)
            contentView.layoutSubtreeIfNeeded()
            if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                contentView.cacheDisplay(in: contentView.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("workspace_left_calc_light.png"))
            }

            // 4. 3-Island Mode: Left MathAcademy + Right-Pinned Reference Tab + Bottom-Right Calculator!
            NSApp.appearance = NSAppearance(named: .darkAqua)
            wc.applyWholeWindowDarkMode(true, syncWebView: false)
            wc.boardVC.collapseFormulaPeek(animated: false)
            wc.setCalculatorDockSide(.right, animated: false)
            wc.academyTabsVC.openNewTab(url: URL(string: "https://mathacademy.com/topics/331")!, select: true)
            wc.pinTabToRight(wc.academyTabsVC.tabs[1])
            wsWin.layoutIfNeeded()
            contentView.layoutSubtreeIfNeeded()
            if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                contentView.cacheDisplay(in: contentView.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("workspace_right_pinned_and_calc_dark.png"))
            }

            // 5. Narrow 820pt Formula Edit Mode (verifying zero Edit Banner overlap with Top-Left Nav Capsule!)
            wc.unpinRightTabToLeft()
            wc.boardVC.enterFormulaEditMode(animated: false)
            wsWin.setFrame(NSRect(x: 0, y: 0, width: 820, height: 680), display: false)
            wsWin.layoutIfNeeded()
            contentView.layoutSubtreeIfNeeded()
            if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                contentView.cacheDisplay(in: contentView.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("workspace_edit_narrow_820_dark.png"))
            }
            _ = wc.boardVC.finishFormulaEditAndCollapse(animated: false)
        }
    }

    // MARK: - 10. Live WKWebView Narrow Reflow Engine Tests (Tasks, Progress Bar, Right Icons, /learn, /topics)

    func testMathAcademyNarrowReflowAcrossTaskLearnAndTopicPages() async throws {
        let darkJS = AcademyResources.readText("dark.js")
        let darkCSS = AcademyResources.readText("dark.css")
        XCTAssertFalse(darkJS.isEmpty)
        XCTAssertFalse(darkCSS.isEmpty)

        let outDir = testBaseDir.appendingPathComponent("academydesk-narrow-web", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func makeConfiguredWebView(width: CGFloat, height: CGFloat = 760) -> (NSWindow, WKWebView) {
            let cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = .nonPersistent()
            let ucc = cfg.userContentController
            ucc.addUserScript(WKUserScript(source: "window.__adInitialDark = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.addUserScript(WKUserScript(source: darkJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let cssData = try! JSONSerialization.data(withJSONObject: darkCSS, options: [.fragmentsAllowed])
            let cssLit = String(data: cssData, encoding: .utf8)!
            let cssInject = """
            (() => {
              const s = document.createElement('style');
              s.id = 'ad-dark-css';
              s.textContent = \(cssLit);
              (document.head || document.documentElement).appendChild(s);
            })();
            """
            ucc.addUserScript(WKUserScript(source: cssInject, injectionTime: .atDocumentStart, forMainFrameOnly: true))

            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: cfg)
            let win = makeTestWindow(size: CGSize(width: width, height: height), borderless: true)
            win.setFrameOrigin(NSPoint(x: -5000, y: -5000))
            win.appearance = NSAppearance(named: .darkAqua)
            win.contentView = wv
            return (win, wv)
        }

        func loadAndReflow(_ wv: WKWebView, html: String, urlString: String) async throws {
            _ = wv.loadHTMLString(html, baseURL: URL(string: urlString)!)
            for _ in 0..<40 {
                try await Task.sleep(nanoseconds: 50_000_000)
                if !wv.isLoading {
                    let ready = (try? await wv.evaluateJavaScript("document.readyState")) as? String
                    if ready == "complete" { break }
                }
            }
            _ = try? await wv.evaluateJavaScript("window.__adReflow && window.__adReflow();")
            try await Task.sleep(nanoseconds: 80_000_000)
        }

        func snapshotWebView(_ wv: WKWebView, name: String) async throws {
            let snapCfg = WKSnapshotConfiguration()
            snapCfg.rect = wv.bounds
            let img = try await wv.takeSnapshot(configuration: snapCfg)
            guard let tiff = img.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                XCTFail("Failed WKWebView snapshot for \(name)")
                return
            }
            try png.write(to: outDir.appendingPathComponent("\(name).png"))
        }

        // Scenario A: Interactive Task / Review Page (fixed 1000px header + 6 progress segments + absolute X + 760px question card + absolute ? + 80px freeResponseLine)
        let taskHTML = """
        <!doctype html>
        <html>
        <head><style>
          body { margin: 0; background: #fff; color: #333; font-family: -apple-system, sans-serif; }
          #topRibbon { position: fixed; top: 0; left: 0; width: 100%; height: 54px; background: #fff; border-bottom: 1px solid #ddd; z-index: 10; }
          #topBar { position: relative; width: 1000px; height: 54px; margin: 0 auto; }
          #progressRow { position: relative; width: 640px; margin: 16px auto 0; display: flex; align-items: center; gap: 14px; }
          #prevBtn, #nextBtn { font-size: 18px; color: #666; cursor: pointer; }
          #progressTrack { display: inline-block; width: 490px; white-space: nowrap; }
          .seg { display: inline-block; width: 72px; height: 7px; border-radius: 4px; border: 1px solid #bbb; margin-right: 6px; vertical-align: middle; overflow: hidden; }
          .seg .fill { width: 100%; height: 100%; background: #0577c7; }
          #closeBtn { position: absolute; left: 955px; top: 15px; font-size: 20px; width: 24px; text-align: center; color: #555; }
          #wrap { width: 1080px; margin: 0 auto; padding: 78px 20px 30px; }
          #questionCard { position: relative; width: 760px; margin: 0 auto; padding: 28px 40px; border: 1px solid #dcdcdc; border-radius: 6px; background: #fff; }
          #qTitle { font-size: 18px; font-weight: 700; color: #1e194e; margin-bottom: 16px; }
          #helpIcon { position: absolute; left: 720px; top: 26px; width: 22px; height: 22px; text-align: center; font-weight: 700; color: #555; }
          .choice { margin: 10px 0; font-size: 15px; }
          .freeResponseLine { margin-top: 16px; margin-left: 80px; }
          #submitBtn { margin-top: 20px; padding: 8px 18px; border-radius: 16px; border: none; background: #888; color: #fff; }
        </style></head>
        <body>
          <div id="topRibbon">
            <div id="topBar">
              <div id="progressRow">
                <span id="prevBtn">&lt;</span>
                <div id="progressTrack">
                  <div class="seg"><div class="fill"></div></div>
                  <div class="seg"></div>
                  <div class="seg"></div>
                  <div class="seg"></div>
                  <div class="seg"></div>
                  <div class="seg"></div>
                </div>
                <span id="nextBtn">&gt;</span>
              </div>
              <div id="closeBtn">&times;</div>
            </div>
          </div>
          <div id="wrap">
            <div id="questionCard">
              <div id="qTitle">Вопрос 1</div>
              <div id="helpIcon">?</div>
              <p>Вычислите интеграл функции с заменой переменной u = x³ − 10.</p>
              <mjx-container display="true"><svg width="460" height="36"><text x="4" y="24">∫ x² (x³ − 10)⁸ dx = (1/27)(x³ − 10)⁹ + C</text></svg></mjx-container>
              <div class="choice">(a) 1/9 (x³ − 10)⁹ + C</div>
              <div class="choice">(b) 1/27 (x³ − 10)⁹ + C</div>
              <div class="freeResponseLine"><input value="1/27" /></div>
              <button id="submitBtn">Отправить</button>
            </div>
          </div>
        </body>
        </html>
        """

        let (winA, wvA) = makeConfiguredWebView(width: 300)
        defer { winA.close() }
        try await loadAndReflow(wvA, html: taskHTML, urlString: "https://mathacademy.com/tasks/99999")
        try await snapshotWebView(wvA, name: "task_300")

        let metrics300 = try await wvA.evaluateJavaScript("""
        (() => {
          const r = (id) => { const b = document.getElementById(id).getBoundingClientRect(); return {l: b.left, r: b.right, t: b.top, b: b.bottom, w: b.width}; };
          const segs = Array.from(document.querySelectorAll('.seg')).map(s => { const b = s.getBoundingClientRect(); return {l: b.left, r: b.right, w: b.width}; });
          return {
            innerW: window.innerWidth,
            scrollW: document.documentElement.scrollWidth,
            narrow: document.documentElement.dataset.adNarrow || '',
            page: document.documentElement.dataset.adPage || '',
            prev: r('prevBtn'),
            next: r('nextBtn'),
            close: r('closeBtn'),
            help: r('helpIcon'),
            card: r('questionCard'),
            submit: r('submitBtn'),
            segs
          };
        })()
        """) as! [String: Any]

        let innerW = (metrics300["innerW"] as! NSNumber).doubleValue
        let scrollW = (metrics300["scrollW"] as! NSNumber).doubleValue
        let nextRect = metrics300["next"] as! [String: NSNumber]
        let closeRect = metrics300["close"] as! [String: NSNumber]
        let helpRect = metrics300["help"] as! [String: NSNumber]
        let cardRect = metrics300["card"] as! [String: NSNumber]
        let segs300 = metrics300["segs"] as! [[String: NSNumber]]

        XCTAssertLessThanOrEqual(scrollW, innerW + 1.0, "Zero horizontal page scroll at 300px! scrollW=\(scrollW) innerW=\(innerW)")
        XCTAssertEqual(metrics300["page"] as? String, "task")
        XCTAssertEqual(segs300.count, 6)
        for seg in segs300 {
            XCTAssertGreaterThanOrEqual(seg["w"]!.doubleValue, 6.0, "Every progress segment must remain visible")
            XCTAssertLessThanOrEqual(seg["r"]!.doubleValue, innerW, "Progress segment must stay inside viewport")
        }
        XCTAssertLessThanOrEqual(closeRect["r"]!.doubleValue, innerW, "Close X button must stay inside 300px viewport")
        XCTAssertLessThanOrEqual(nextRect["r"]!.doubleValue, closeRect["l"]!.doubleValue + 1.0, "Progress '>' arrow must NOT collide with external X button!")
        XCTAssertLessThanOrEqual(helpRect["r"]!.doubleValue, cardRect["r"]!.doubleValue + 1.0, "Help '?' icon must stay inside card")
        XCTAssertLessThanOrEqual(helpRect["r"]!.doubleValue, innerW, "Help '?' icon must stay inside 300px viewport")
        XCTAssertGreaterThanOrEqual(cardRect["w"]!.doubleValue, innerW - 28.0, "Question card must stretch to fill narrow column instead of shrinking to min-content! cardW=\(cardRect["w"]!.doubleValue) innerW=\(innerW)")

        // Resize to 420px and verify clean snapshot & zero scroll
        winA.setFrame(NSRect(x: 0, y: 0, width: 420, height: 760), display: true)
        wvA.frame = NSRect(x: 0, y: 0, width: 420, height: 760)
        _ = try? await wvA.evaluateJavaScript("window.__adReflow && window.__adReflow();")
        try await Task.sleep(nanoseconds: 80_000_000)
        try await snapshotWebView(wvA, name: "task_420")

        // Resize wide (1220px): all narrow markers must cleanly clear!
        winA.setFrame(NSRect(x: 0, y: 0, width: 1220, height: 760), display: true)
        wvA.frame = NSRect(x: 0, y: 0, width: 1220, height: 760)
        _ = try? await wvA.evaluateJavaScript("window.__adReflow && window.__adReflow();")
        try await Task.sleep(nanoseconds: 80_000_000)
        let wideMarkedCount = (try await wvA.evaluateJavaScript("document.querySelectorAll('[data-ad-fit],[data-ad-progress-seg],[data-ad-pin-right]').length") as! NSNumber).intValue
        XCTAssertEqual(wideMarkedCount, 0, "Wide viewport (>1120px) must restore native layout with zero narrow markers")

        // Scenario B: Table-based 10-segment progress bar + table-based question card (td width=700) at 320px!
        let tableTaskHTML = """
        <!doctype html>
        <html>
        <head><style>
          body { margin: 0; background: #fff; color: #333; font-family: -apple-system, sans-serif; }
          #hdr { width: 960px; margin: 12px auto; }
          .tseg { display: inline-block; width: 68px; height: 8px; border: 1px solid #aaa; border-radius: 4px; margin-right: 4px; }
          .tseg.done { background: #0577c7; border-color: #0577c7; }
          #qTbl { width: 760px; margin: 24px auto; border: 1px solid #ddd; padding: 14px; }
        </style></head>
        <body>
          <table id="hdr"><tr>
            <td id="tPrev">&lt;</td>
            <td><div id="tTrack">
              <div class="tseg done"></div><div class="tseg done"></div><div class="tseg"></div><div class="tseg"></div><div class="tseg"></div>
              <div class="tseg"></div><div class="tseg"></div><div class="tseg"></div><div class="tseg"></div><div class="tseg"></div>
            </div></td>
            <td id="tNext">&gt;</td>
            <td id="tClose">&times;</td>
          </tr></table>
          <table id="qTbl"><tr>
            <td style="width:700px;">Вопрос 2: найдите производную сложной функции.</td>
            <td id="tHelp" style="width:24px;text-align:right;">?</td>
          </tr></table>
        </body>
        </html>
        """
        let (winB, wvB) = makeConfiguredWebView(width: 320)
        defer { winB.close() }
        try await loadAndReflow(wvB, html: tableTaskHTML, urlString: "https://mathacademy.com/reviews/777")
        try await snapshotWebView(wvB, name: "task_table_320")

        let metricsB = try await wvB.evaluateJavaScript("""
        (() => {
          const r = (id) => { const b = document.getElementById(id).getBoundingClientRect(); return {l: b.left, r: b.right, w: b.width}; };
          return {
            innerW: window.innerWidth,
            scrollW: document.documentElement.scrollWidth,
            tClose: r('tClose'),
            tHelp: r('tHelp')
          };
        })()
        """) as! [String: Any]
        XCTAssertLessThanOrEqual((metricsB["scrollW"] as! NSNumber).doubleValue, (metricsB["innerW"] as! NSNumber).doubleValue + 1.0, "Table-based 10-segment task page must have zero horizontal scroll at 320px!")
        XCTAssertLessThanOrEqual(((metricsB["tClose"] as! [String: NSNumber])["r"]!).doubleValue, 321.0)
        XCTAssertLessThanOrEqual(((metricsB["tHelp"] as! [String: NSNumber])["r"]!).doubleValue, 321.0)
    }

    // MARK: - 11. Opt-In Showcase Screenshot Generator (ACADEMYDESK_EXPORT_DOCS_SCREENSHOTS=1)

    func testExportShowcaseScreenshotsWhenRequested() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["ACADEMYDESK_EXPORT_DOCS_SCREENSHOTS"],
              !outPath.isEmpty else {
            return
        }
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let (wsCache, wsCacheDir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: wsCacheDir) }

        let wsSettings = AppSettings.makeForTesting()
        wsSettings.isDarkMode = true
        wsSettings.calculatorMode = .scientific
        wsSettings.calculatorDockSide = .left
        wsSettings.academyIslandWidth = 450
        wsSettings.calculatorIslandWidth = 430
        wsSettings.referenceIslandWidth = 410
        wsSettings.scientificCalcHeight = 304

        let wc = WorkspaceWindowController(settings: wsSettings, cache: wsCache)
        guard let wsWin = wc.window, let contentView = wsWin.contentView else {
            XCTFail("Missing workspace window")
            return
        }
        defer { wsWin.close() }
        wsWin.setFrame(NSRect(x: -5000, y: -5000, width: 1440, height: 880), display: true)

        // Load clean, realistic showcase HTML into Left MathAcademy tab (zero personal data!)
        let lessonHTML = """
        <!doctype html>
        <html>
        <head><style>
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; background: #1a1a1c; color: #e5e5ea; padding: 14px 16px 24px; }
          body.light { background: #fbfbfd; color: #1d1d1f; }
          .bar { display: flex; align-items: center; gap: 10px; padding-bottom: 14px; border-bottom: 1px solid rgba(128,128,128,0.22); margin-bottom: 16px; }
          .arrow { color: #8e8e93; font-size: 16px; font-weight: 500; }
          .track { display: flex; flex: 1; gap: 5px; }
          .seg { flex: 1; height: 6px; border-radius: 99px; background: rgba(142,142,147,0.24); overflow: hidden; }
          .seg.on { background: #2e89ff; }
          .card { border: 1px solid rgba(142,142,147,0.22); border-radius: 10px; padding: 18px 18px 20px; background: rgba(255,255,255,0.02); }
          body.light .card { background: #ffffff; }
          .hdr { display: flex; justify-content: space-between; align-items: center; margin-bottom: 14px; }
          .qtitle { font-size: 17px; font-weight: 700; color: #7db4ff; }
          body.light .qtitle { color: #1b4f9c; }
          .help { color: #8e8e93; font-weight: 700; font-size: 15px; }
          .prompt { font-size: 15px; line-height: 1.5; margin: 0 0 18px; }
          .math { font-family: "Times New Roman", Georgia, serif; font-size: 19px; letter-spacing: 0.2px; }
          .opt { display: flex; align-items: center; gap: 12px; margin: 11px 0; font-size: 15px; }
          .badge { width: 24px; height: 24px; border-radius: 50%; border: 1px solid rgba(142,142,147,0.35); display: inline-flex; align-items: center; justify-content: center; font-size: 12px; font-weight: 600; color: #aeaeb2; flex-shrink: 0; }
          .opt.sel .badge { background: #2e89ff; border-color: #2e89ff; color: #fff; }
          .btn { margin-top: 20px; display: inline-block; padding: 8px 20px; border-radius: 18px; background: #2e89ff; color: #fff; font-size: 13px; font-weight: 600; }
        </style></head>
        <body>
          <div class="bar">
            <span class="arrow">&lsaquo;</span>
            <div class="track">
              <div class="seg on"></div><div class="seg on"></div><div class="seg"></div><div class="seg"></div><div class="seg"></div><div class="seg"></div>
            </div>
            <span class="arrow">&rsaquo;</span>
            <span class="arrow">&times;</span>
          </div>
          <div class="card">
            <div class="hdr"><span class="qtitle">Question 2</span><span class="help">?</span></div>
            <p class="prompt">Evaluate &nbsp;<span class="math">&int; x&sup2;(x&sup3; &minus; 10)<sup>8</sup> dx</span>.</p>
            <div class="opt"><span class="badge">a</span><span class="math"><sup>1</sup>&frasl;<sub>9</sub> (x&sup3; &minus; 10)<sup>9</sup> + C</span></div>
            <div class="opt"><span class="badge">b</span><span class="math"><sup>1</sup>&frasl;<sub>9</sub> (x&sup3; &minus; 10)<sup>6</sup> + C</span></div>
            <div class="opt sel"><span class="badge">c</span><span class="math"><sup>1</sup>&frasl;<sub>27</sub> (x&sup3; &minus; 10)<sup>9</sup> + C</span></div>
            <div class="opt"><span class="badge">d</span><span class="math"><sup>1</sup>&frasl;<sub>10</sub> (x&sup3; &minus; 10)<sup>7</sup> + C</span></div>
            <div class="opt"><span class="badge">e</span><span class="math"><sup>1</sup>&frasl;<sub>3</sub> (x&sup3; &minus; 10)<sup>8</sup> + C</span></div>
            <div class="btn">Submit</div>
          </div>
        </body>
        </html>
        """

        let referenceHTML = """
        <!doctype html>
        <html>
        <head><style>
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; background: #1a1a1c; color: #e5e5ea; padding: 14px 16px 24px; }
          .tag { font-size: 11px; text-transform: uppercase; letter-spacing: 0.7px; color: #7db4ff; font-weight: 700; margin-bottom: 6px; }
          h2 { margin: 0 0 12px; font-size: 18px; font-weight: 700; }
          .box { border: 1px solid rgba(125,180,255,0.28); background: rgba(46,137,255,0.09); border-radius: 10px; padding: 12px 14px; margin: 12px 0 16px; }
          .math { font-family: "Times New Roman", Georgia, serif; font-size: 17px; }
          p { font-size: 13.5px; line-height: 1.55; color: #c7c7cc; margin: 8px 0; }
          .step { border-left: 2px solid #2e89ff; padding-left: 10px; margin: 12px 0; }
          .step strong { color: #f2f2f7; }
        </style></head>
        <body>
          <div class="tag">Topic Reference</div>
          <h2>Integration by Substitution</h2>
          <p>When an integrand contains a composite function <span class="math">f(g(x))</span> multiplied by <span class="math">g'(x)</span>, let <span class="math">u = g(x)</span>:</p>
          <div class="box"><span class="math">&int; f(g(x)) &middot; g'(x) dx = &int; f(u) du</span></div>
          <div class="step">
            <p><strong>1. Choose u:</strong> Pick the inner expression whose derivative appears as a factor.</p>
            <p><strong>2. Differentiate:</strong> Write <span class="math">du = g'(x) dx</span> and isolate <span class="math">dx</span>.</p>
            <p><strong>3. Substitute back:</strong> After integrating in <span class="math">u</span>, replace <span class="math">u</span> with <span class="math">g(x)</span>.</p>
          </div>
        </body>
        </html>
        """

        // Load clean showcase content into left WebView
        if let leftTab = wc.academyTabsVC.activeTab {
            leftTab.webView.loadHTMLString(lessonHTML, baseURL: nil)
            try await Task.sleep(nanoseconds: 250_000_000)
            leftTab.revealWebView()
        }

        // Draw expressive, clean vector strokes on main lesson canvas & Formula Peek
        func drawPoly(on cv: InfiniteCanvasView, color: InkColorID, width: Double, pts: [(Double, Double)]) {
            let oldColor = cv.inkColor
            let oldWidth = cv.penWidth
            cv.inkColor = color
            cv.penWidth = width
            let mapped = pts.map { NSPoint(x: $0.0, y: $0.1) }
            drawCurve(on: cv, in: wsWin, points: mapped, t: 1.0)
            cv.inkColor = oldColor
            cv.penWidth = oldWidth
        }

        // Clean flowing calculus sketch curves in center canvas (x: 520..920)
        var wavePts: [(Double, Double)] = []
        for i in 0...25 {
            let t = Double(i) / 25.0
            wavePts.append((540.0 + t * 340.0, 420.0 + sin(t * Double.pi * 2.2) * 58.0))
        }
        drawPoly(on: wc.boardVC.lessonCanvasView, color: .blue, width: 2.6, pts: wavePts)

        var parabolaPts: [(Double, Double)] = []
        for i in 0...32 {
            let u = -1.0 + 2.0 * (Double(i) / 32.0)
            parabolaPts.append((710.0 + u * 130.0, 275.0 + (1.0 - u * u) * 76.0))
        }
        drawPoly(on: wc.boardVC.lessonCanvasView, color: .amber, width: 2.4, pts: parabolaPts)

        // Axes & annotation arcs
        drawPoly(on: wc.boardVC.lessonCanvasView, color: .primary, width: 2.0, pts: [(535, 360), (620, 360), (740, 360), (885, 360)])
        drawPoly(on: wc.boardVC.lessonCanvasView, color: .primary, width: 2.0, pts: [(710, 230), (710, 340), (710, 495)])
        var spiralPts: [(Double, Double)] = []
        for i in 0...34 {
            let t = Double(i) / 34.0
            let th = t * 3.1 * Double.pi
            let r = 16.0 + t * 42.0
            spiralPts.append((625.0 + cos(th) * r, 585.0 + sin(th) * r))
        }
        drawPoly(on: wc.boardVC.lessonCanvasView, color: .green, width: 2.2, pts: spiralPts)

        // Populate Formula Peek sheet with clean curves
        wc.boardVC.enterFormulaEditMode(animated: false)
        wsWin.layoutIfNeeded()
        var peekCurve1: [(Double, Double)] = []
        var peekCurve2: [(Double, Double)] = []
        for i in 0...20 {
            let t = Double(i) / 20.0
            peekCurve1.append((540.0 + t * 240.0, 420.0 + sin(t * Double.pi * 2.0) * 30.0))
            peekCurve2.append((540.0 + t * 240.0, 350.0 + cos(t * Double.pi * 2.5) * 24.0))
        }
        drawPoly(on: wc.boardVC.formulasCanvasView, color: .amber, width: 2.4, pts: peekCurve1)
        drawPoly(on: wc.boardVC.formulasCanvasView, color: .blue, width: 2.2, pts: peekCurve2)
        _ = wc.boardVC.finishFormulaEditAndCollapse(animated: false)

        // 1. Hero Dark Screenshot (MathAcademy Left + Calculator Bottom-Left + Canvas + Formula Peek!)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        wc.applyWholeWindowDarkMode(true, syncWebView: false)
        wc.boardVC.openFormulaPeek(animated: false)
        wsWin.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 150_000_000)
        if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("hero-dark.png"))
        }

        // 2. Three-Island Mode Dark Screenshot (Left MathAcademy + Right-Pinned Reference Tab + Bottom-Right Calculator!)
        wc.boardVC.collapseFormulaPeek(animated: false)
        wc.setCalculatorDockSide(.right, animated: false)
        wc.academyTabsVC.openNewTab(url: nil, select: true)
        if let refTab = wc.academyTabsVC.tabs.last {
            refTab.webView.loadHTMLString(referenceHTML, baseURL: nil)
            try await Task.sleep(nanoseconds: 250_000_000)
            refTab.revealWebView()
            wc.pinTabToRight(refTab)
        }
        wsWin.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 150_000_000)
        if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("three-islands-dark.png"))
        }

        // 3. Four-Island Split Mode (Left MathAcademy + Calculator; Right Reference Tab TOP + AI ChatGPT/Gemini BOTTOM!)
        wc.setCalculatorDockSide(.left, animated: false)
        wc.setAIAssistantOpen(true, provider: .chatgpt, animated: false)
        let aiMockHTML = """
        <!doctype html>
        <html>
        <head><style>
          * { box-sizing: border-box; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, sans-serif; background: #1a1a1c; color: #ececf1; padding: 14px 16px; display: flex; flex-direction: column; gap: 12px; }
          .user { align-self: flex-end; background: #2c2c30; padding: 9px 13px; border-radius: 14px; font-size: 13px; max-width: 88%; }
          .bot { font-size: 13px; line-height: 1.5; color: #d1d1d6; }
          .code { background: rgba(46,137,255,0.10); border: 1px solid rgba(125,180,255,0.24); border-radius: 9px; padding: 8px 12px; font-family: "Times New Roman", serif; font-size: 15px; margin: 8px 0; color: #e5e5ea; }
          .input { margin-top: 6px; border: 1px solid rgba(255,255,255,0.14); border-radius: 14px; padding: 8px 12px; color: #8e8e93; font-size: 12.5px; }
        </style></head>
        <body>
          <div class="user">Why is the coefficient 1/27 instead of 1/9 here?</div>
          <div class="bot">
            With <strong>u = x&sup3; &minus; 10</strong>, differentiating gives <strong>du = 3x&sup2; dx</strong>, so <strong>x&sup2; dx = (1/3) du</strong>:
            <div class="code">&int; u<sup>8</sup> &middot; (1/3) du = (1/3) &middot; (u<sup>9</sup> / 9) + C = 1/27 (x&sup3; &minus; 10)<sup>9</sup> + C</div>
            The extra factor of 1/3 comes from du = 3x&sup2; dx.
          </div>
          <div class="input">Ask ChatGPT anything about this lesson…</div>
        </body>
        </html>
        """
        if let aiWV = wc.aiAssistantVC.activeWebView {
            aiWV.loadHTMLString(aiMockHTML, baseURL: nil)
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        wsWin.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 150_000_000)
        if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("ai-split-dark.png"))
        }

        // 4. Light Mode Showcase Screenshot (with properly synced light tab chrome!)
        wc.setAIAssistantOpen(false, animated: false)
        wc.unpinRightTabToLeft(animated: false)
        wc.setCalculatorDockSide(.left, animated: false)
        wc.boardVC.openFormulaPeek(animated: false)
        wsSettings.isDarkMode = false
        if let leftTab = wc.academyTabsVC.tabs.first {
            _ = try? await leftTab.webView.evaluateJavaScript("document.body.classList.add('light');")
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        wc.applyWholeWindowDarkMode(false, syncWebView: false)
        wsWin.layoutIfNeeded()
        contentView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 150_000_000)
        if let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("hero-light.png"))
        }
    }

    // MARK: - 12. Freeform Tool Cursors & All-WebView 120Hz Smooth Scroll E2E

    func testFreeformToolCursorsAndVisualPreview() throws {
        let (wsCache, wsCacheDir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: wsCacheDir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: wsCache)
        guard let win = wc.window else {
            XCTFail("Missing workspace window")
            return
        }
        defer { win.close() }
        win.setFrame(NSRect(x: -4000, y: -4000, width: 1400, height: 860), display: true)
        win.layoutIfNeeded()

        let canvas = wc.boardVC.lessonCanvasView!
        let openPt = NSPoint(x: win.frame.width * 0.65, y: win.frame.height * 0.5)

        // 1. Pen cursor (clean monochrome Freeform 45° pencil with tip hotSpot)
        canvas.activeTool = .pen
        canvas.inkColor = .primary
        canvas.penWidth = 2.5
        let penPrimary = canvas.desiredCanvasCursor(windowPoint: openPt)
        XCTAssertTrue(penPrimary === canvas.desiredCanvasCursor(windowPoint: openPt), "Pen cursor must be cached")
        XCTAssertFalse(penPrimary === NSCursor.crosshair, "Pen must use Freeform pencil cursor, not generic crosshair")
        XCTAssertEqual(penPrimary.hotSpot, NSPoint(x: 4, y: 4), "Pencil hotspot must sit at top-left graphite tip (extending down-right like Freeform)")
        XCTAssertEqual(penPrimary.image.representations.count, 2, "Custom cursor must carry 2x + 1x representations")

        // Monochrome Freeform pencil does not tint by color or width
        canvas.inkColor = .blue
        canvas.penWidth = 4.5
        let penBlueBold = canvas.desiredCanvasCursor(windowPoint: openPt)
        XCTAssertTrue(penBlueBold === penPrimary, "Freeform pencil cursor stays clean monochrome across ink colors/widths")

        // 2. Highlighter cursor (tilted translucent chisel)
        canvas.activeTool = .highlighter
        let hlBlue = canvas.desiredCanvasCursor(windowPoint: openPt)
        XCTAssertFalse(hlBlue === penBlueBold, "Highlighter must have its own chisel cursor distinct from pen")
        XCTAssertFalse(hlBlue === NSCursor.crosshair)

        // 3. Eraser cursor (hollow ring, distinct for object vs partial)
        canvas.activeTool = .eraser
        canvas.eraserKind = .object
        let eraserObject = canvas.desiredCanvasCursor(windowPoint: openPt)
        canvas.eraserKind = .partial
        let eraserPartial = canvas.desiredCanvasCursor(windowPoint: openPt)
        XCTAssertFalse(eraserObject === eraserPartial, "Object vs partial eraser must have distinct cursors")
        XCTAssertFalse(eraserObject === penPrimary)

        // 4. Lasso / Select cursor (precision crosshair + Freeform lasso loop)
        canvas.activeTool = .select
        let lasso = canvas.desiredCanvasCursor(windowPoint: openPt)
        XCTAssertFalse(lasso === NSCursor.arrow, "Lasso tool must show custom Freeform lasso cursor")
        XCTAssertEqual(lasso.hotSpot, NSPoint(x: 9, y: 9), "Lasso hotspot must align with precision crosshair center")

        // 5. Hand tool & temporary Space pan -> native openHand
        canvas.activeTool = .hand
        XCTAssertTrue(canvas.desiredCanvasCursor(windowPoint: openPt) === NSCursor.openHand)

        canvas.activeTool = .pen
        canvas.isSpacePanHeld = true
        XCTAssertTrue(canvas.desiredCanvasCursor(windowPoint: openPt) === NSCursor.openHand)
        canvas.isSpacePanHeld = false
        XCTAssertTrue(canvas.desiredCanvasCursor(windowPoint: openPt) === penBlueBold)

        // 6. Optional visual contact-sheet export for inspection (ACADEMYDESK_EXPORT_CURSOR_PREVIEW=/path/to.png)
        if let previewPath = ProcessInfo.processInfo.environment["ACADEMYDESK_EXPORT_CURSOR_PREVIEW"],
           !previewPath.isEmpty {
            let entries: [(String, NSCursor)] = [
                ("Pencil", CanvasCursorFactory.penCursor(color: .primary, penWidth: 2.5, zoom: 1.0, isDark: true)),
                ("HL Yellow", CanvasCursorFactory.highlighterCursor(color: .primary, zoom: 1.0, isDark: true)),
                ("HL Green", CanvasCursorFactory.highlighterCursor(color: .green, zoom: 1.0, isDark: true)),
                ("Eraser Obj", CanvasCursorFactory.eraserCursor(kind: .object, isDark: true)),
                ("Eraser Part", CanvasCursorFactory.eraserCursor(kind: .partial, isDark: true)),
                ("Lasso", CanvasCursorFactory.lassoCursor()),
                ("Resize NWSE", CanvasCursorFactory.diagonalResizeCursor(nwse: true)),
                ("Resize NESW", CanvasCursorFactory.diagonalResizeCursor(nwse: false))
            ]
            let cellW: CGFloat = 92
            let rowH: CGFloat = 94
            let width = Int(cellW) * entries.count
            let height = Int(rowH) * 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width * 2,
                pixelsHigh: height * 2,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { return }
            rep.size = NSSize(width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let darkBg = NSColor(srgbRed: 0.110, green: 0.114, blue: 0.125, alpha: 1.0)
            let lightBg = NSColor(srgbRed: 0.973, green: 0.973, blue: 0.965, alpha: 1.0)
            darkBg.setFill()
            NSRect(x: 0, y: rowH, width: CGFloat(width), height: rowH).fill()
            lightBg.setFill()
            NSRect(x: 0, y: 0, width: CGFloat(width), height: rowH).fill()
            for (idx, item) in entries.enumerated() {
                let x = CGFloat(idx) * cellW
                let img = item.1.image
                // Draw at 2x visual zoom so details are effortless to inspect!
                let drawSize = NSSize(width: img.size.width * 1.6, height: img.size.height * 1.6)
                for (rowIdx, isDarkRow) in [(1, true), (0, false)] {
                    let rowY = CGFloat(rowIdx) * rowH
                    let r = NSRect(
                        x: x + (cellW - drawSize.width) * 0.5,
                        y: rowY + (rowH - drawSize.height) * 0.5 + 8,
                        width: drawSize.width,
                        height: drawSize.height
                    )
                    img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1.0)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 10, weight: .medium),
                        .foregroundColor: isDarkRow ? NSColor.white.withAlphaComponent(0.75) : NSColor.black.withAlphaComponent(0.75)
                    ]
                    let label = NSAttributedString(string: item.0, attributes: attrs)
                    let ls = label.size()
                    label.draw(at: NSPoint(x: x + (cellW - ls.width) * 0.5, y: rowY + 8))
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: previewPath))
        }
    }

    func testWebSmoothScrollAcrossAllWebViewsAndShadowDOM() async throws {
        let (wsCache, wsCacheDir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: wsCacheDir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: wsCache)
        guard let wsWin = wc.window else {
            XCTFail("Missing workspace window")
            return
        }
        defer { wsWin.close() }
        wsWin.setFrame(NSRect(x: -5000, y: -5000, width: 1400, height: 860), display: true)

        // 1. Verify WebSmoothScroll userScript is installed on BOTH MathAcademy tabs AND AI (ChatGPT + Gemini) WebViews!
        let academyScripts = wc.academyTabsVC.tabs.first?.webView.configuration.userContentController.userScripts ?? []
        XCTAssertTrue(
            academyScripts.contains(where: { $0.source.contains("__adSmoothScrollInstalled") }),
            "MathAcademy WKWebView must have WebSmoothScroll installed"
        )

        wc.setAIAssistantOpen(true, animated: false)
        wc.aiAssistantVC.selectProvider(.chatgpt, animated: false)
        let gptScripts = wc.aiAssistantVC.activeWebView?.configuration.userContentController.userScripts ?? []
        XCTAssertTrue(
            gptScripts.contains(where: { $0.source.contains("__adSmoothScrollInstalled") }),
            "ChatGPT WKWebView must have WebSmoothScroll installed"
        )

        wc.aiAssistantVC.selectProvider(.gemini, animated: false)
        let geminiScripts = wc.aiAssistantVC.activeWebView?.configuration.userContentController.userScripts ?? []
        XCTAssertTrue(
            geminiScripts.contains(where: { $0.source.contains("__adSmoothScrollInstalled") }),
            "Gemini WKWebView must have WebSmoothScroll installed"
        )

        // 2. Verify live smooth scroll physics on window + nested overflow-y container + Shadow DOM container!
        let cfg = WKWebViewConfiguration()
        WebSmoothScroll.install(into: cfg.userContentController)
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 600), configuration: cfg)
        let testWin = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 420, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        testWin.isReleasedWhenClosed = false
        testWin.contentView = wv
        testWin.orderFront(nil)
        defer { testWin.close() }

        let html = """
        <!doctype html>
        <html>
        <head><style>
          body { margin: 0; height: 2400px; }
          #inner { position: fixed; left: 10px; top: 10px; width: 180px; height: 200px; overflow-y: auto; }
          #inner .pad { height: 1200px; }
          #shadowHost { position: fixed; left: 210px; top: 10px; width: 180px; height: 200px; }
        </style></head>
        <body>
          <div id="inner"><div class="pad"></div></div>
          <div id="shadowHost"></div>
          <script>
            const sr = document.getElementById('shadowHost').attachShadow({ mode: 'open' });
            sr.innerHTML = '<div id="sScroll" style="width:180px;height:200px;overflow-y:auto;"><div style="height:1200px;"></div></div>';
            window.__sScroll = sr.getElementById('sScroll');
          </script>
        </body>
        </html>
        """
        wv.loadHTMLString(html, baseURL: URL(string: "https://example.com/")!)
        for _ in 0..<40 {
            if let ready = try? await wv.evaluateJavaScript("Boolean(window.__adSmoothScrollInstalled && window.__sScroll)") as? Bool, ready {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        func waitForScrollValue(_ expr: String, targetMin: Double) async throws -> Double {
            var latest = 0.0
            for _ in 0..<40 {
                latest = (try await wv.evaluateJavaScript(expr) as! NSNumber).doubleValue
                if latest >= targetMin { return latest }
                try await Task.sleep(nanoseconds: 40_000_000)
            }
            return latest
        }

        // Smooth scroll nested container (ChatGPT style)
        _ = try await wv.evaluateJavaScript("window.__adSmoothWheel(80, 100, 0, 180);")
        let innerTop = try await waitForScrollValue("document.getElementById('inner').scrollTop", targetMin: 155.0)
        XCTAssertGreaterThan(innerTop, 150.0, "Nested ChatGPT-style container must smoothly scroll to target (got \(innerTop))")
        XCTAssertLessThan(innerTop, 200.0)

        // Smooth scroll open Shadow DOM container (Gemini style)
        _ = try await wv.evaluateJavaScript("window.__adSmoothWheel(280, 100, 0, 160);")
        let shadowTop = try await waitForScrollValue("window.__sScroll.scrollTop", targetMin: 135.0)
        XCTAssertGreaterThan(shadowTop, 130.0, "Shadow DOM Gemini-style container must smoothly scroll to target (got \(shadowTop))")

        // Smooth scroll main document window (MathAcademy style)
        _ = try await wv.evaluateJavaScript("window.__adSmoothWheel(200, 420, 0, 220);")
        let winY = try await waitForScrollValue("window.scrollY", targetMin: 185.0)
        XCTAssertGreaterThan(winY, 180.0, "Document window must smoothly scroll to target (got \(winY))")
    }

    func testWebSmoothScrollBottomRecoveryBodyScrollerAndDeltaCaps() async throws {
        // 1. Verify discrete mouse wheel delta scaling compresses accelerated bursts and caps per-event impulse
        if let cgBurst = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -20, wheel2: 0, wheel3: 0),
           let nsBurst = NSEvent(cgEvent: cgBurst) {
            let (_, burstDY) = WebSmoothScroll.discreteWheelDOMDeltas(from: nsBurst)
            XCTAssertGreaterThan(burstDY, 100.0)
            XCTAssertLessThanOrEqual(burstDY, 180.5, "Accelerated discrete wheel burst must be capped <= 180px per event (got \(burstDY))")
        }
        if let cgTick = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0),
           let nsTick = NSEvent(cgEvent: cgTick) {
            let (_, tickDY) = WebSmoothScroll.discreteWheelDOMDeltas(from: nsTick)
            XCTAssertGreaterThanOrEqual(tickDY, 24.0)
            XCTAssertLessThanOrEqual(tickDY, 45.0, "Single discrete wheel notch should move ~34px (got \(tickDY))")
        }

        let darkCSS = AcademyResources.readText("dark.css")

        // 2. MathAcademy-style dark lesson page (html.mat-dark + overflow-x: clip + fixed header + bottom spacer):
        //    Scroll ALL THE WAY DOWN to the bottom, then smoothly scroll BACK UP to top without ever sticking!
        let cfg1 = WKWebViewConfiguration()
        WebSmoothScroll.install(into: cfg1.userContentController)
        let wv1 = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 780), configuration: cfg1)
        let win1 = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 460, height: 780),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win1.isReleasedWhenClosed = false
        win1.contentView = wv1
        win1.orderFront(nil)
        defer { win1.close() }

        let lessonHTML = """
        <!doctype html>
        <html class="mat-dark" data-ad-page="task">
        <head><style>
        \(darkCSS)
        body { margin: 0; }
        #header { position: fixed; top: 0; left: 0; right: 0; height: 48px; background: #222; z-index: 50; }
        #wrap { padding-top: 60px; height: 2200px; }
        </style></head>
        <body><div id="header">Progress</div><div id="wrap">Lesson content</div></body>
        </html>
        """
        wv1.loadHTMLString(lessonHTML, baseURL: URL(string: "https://mathacademy.com/tasks/12345")!)
        for _ in 0..<40 {
            if let ready = try? await wv1.evaluateJavaScript("document.readyState === 'complete' && Boolean(window.__adSmoothWheel)") as? Bool, ready {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        func waitForCondition(_ wv: WKWebView, expr: String, check: (Double) -> Bool) async throws -> Double {
            var latest = 0.0
            for _ in 0..<60 {
                latest = (try await wv.evaluateJavaScript(expr) as! NSNumber).doubleValue
                if check(latest) { return latest }
                try await Task.sleep(nanoseconds: 40_000_000)
            }
            return latest
        }

        // Scroll down in bursts all the way to the very bottom
        var bottomY = 0.0
        for _ in 0..<4 {
            _ = try await wv1.evaluateJavaScript("window.__adSmoothWheel(200, 400, 0, 600);")
            bottomY = try await waitForCondition(wv1, expr: "window.scrollY") { $0 >= bottomY + 350.0 || $0 >= 1400.0 }
            if bottomY >= 1400.0 { break }
        }
        XCTAssertGreaterThan(bottomY, 1300.0, "Must reach bottom of MathAcademy lesson page (got \(bottomY))")

        // Now scroll UP repeatedly and verify smooth recovery all the way back to top (0)!
        var recoveredY = bottomY
        for _ in 0..<5 {
            _ = try await wv1.evaluateJavaScript("window.__adSmoothWheel(200, 400, 0, -600);")
            let target = max(15.0, recoveredY - 350.0)
            recoveredY = try await waitForCondition(wv1, expr: "window.scrollY") { $0 <= target }
            if recoveredY <= 15.0 { break }
        }
        XCTAssertLessThan(recoveredY, 20.0, "Must recover all the way back to top when scrolling UP from bottom (got \(recoveredY))")

        // 3. Independent document.body scroller (html, body { height: 100%; } body { overflow-y: auto; }):
        //    Must scroll DOWN and cleanly BACK UP (previously locked at 0)!
        let cfg2 = WKWebViewConfiguration()
        WebSmoothScroll.install(into: cfg2.userContentController)
        let wv2 = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 780), configuration: cfg2)
        let win2 = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 460, height: 780),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win2.isReleasedWhenClosed = false
        win2.contentView = wv2
        win2.orderFront(nil)
        defer { win2.close() }

        let bodyScrollHTML = """
        <!doctype html>
        <html class="mat-dark" data-ad-page="task">
        <head><style>
        \(darkCSS)
        html, body { height: 100%; margin: 0; }
        body { overflow-y: auto; }
        #wrap { height: 2200px; }
        </style></head>
        <body><div id="wrap">Body scroll page</div></body>
        </html>
        """
        wv2.loadHTMLString(bodyScrollHTML, baseURL: URL(string: "https://mathacademy.com/tasks/99999")!)
        for _ in 0..<40 {
            if let ready = try? await wv2.evaluateJavaScript("document.readyState === 'complete' && Boolean(window.__adSmoothWheel)") as? Bool, ready {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        _ = try await wv2.evaluateJavaScript("window.__adSmoothWheel(200, 400, 0, 500);")
        let bodyDownY = try await waitForCondition(wv2, expr: "document.body.scrollTop") { $0 >= 420.0 }
        XCTAssertGreaterThan(bodyDownY, 420.0, "Independent document.body scroller must scroll DOWN cleanly (got \(bodyDownY))")

        _ = try await wv2.evaluateJavaScript("window.__adSmoothWheel(200, 400, 0, -500);")
        let bodyUpY = try await waitForCondition(wv2, expr: "document.body.scrollTop") { $0 <= 20.0 }
        XCTAssertLessThan(bodyUpY, 20.0, "Independent document.body scroller must scroll BACK UP cleanly (got \(bodyUpY))")
    }

    // MARK: - 13. Passive /learn Progress DOM Parser, Native Pill + Popover & Hover Popup Re-Anchoring

    func testLearnProgressDOMParserAndNativeProgressPill() async throws {
        let (wsCache, wsCacheDir) = try makeTestCache()
        defer { try? FileManager.default.removeItem(at: wsCacheDir) }

        let settings = AppSettings.makeForTesting()
        let wc = WorkspaceWindowController(settings: settings, cache: wsCache)
        guard let wsWin = wc.window else {
            XCTFail("Missing workspace window")
            return
        }
        defer { wsWin.close() }
        wsWin.setFrame(NSRect(x: -5000, y: -5000, width: 1440, height: 860), display: true)
        wsWin.layoutIfNeeded()

        // 1. Live WKWebView running dark.css + dark.js on realistic MathAcademy /learn HTML (zero network calls!)
        let darkCSS = AcademyResources.readText("dark.css")
        let darkJS = AcademyResources.readText("dark.js")
        let cfg = WKWebViewConfiguration()
        let testWV = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 780), configuration: cfg)
        let hostWin = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 420, height: 780),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hostWin.isReleasedWhenClosed = false
        hostWin.contentView = testWV
        hostWin.orderFront(nil)
        defer { hostWin.close() }

        let learnHTML = """
        <!doctype html>
        <html>
        <head><style>
          body { margin: 0; background: #1a1a1a; color: #ddd; font-family: -apple-system, sans-serif; }
          #incompleteTasks { height: 420px; }
          #courseFrame { padding: 14px; border: 1px solid #333; margin-top: 16px; }
          #progressPopup { position: absolute; top: 48px; left: 20px; width: 320px; height: 180px; background: #222; box-shadow: 0 8px 24px rgba(0,0,0,0.5); z-index: 50; display: none; }
          #outlinePopup { display: none; }
        </style></head>
        <body>
          <div id="container">
            <div id="incompleteTasks"><div class="taskUnlocked">Обзор — 4 XP</div></div>
            <div id="sidebar">
              <div id="courseFrame" class="sidebarFrame">
                <div id="courseHeader">
                  <div>МАТЕМАТИКА ДЛЯ МАШИННОГО ОБУЧЕНИЯ</div>
                  <div class="pct">8%</div>
                </div>
                <div id="estimatedCompletion">Ожидаемое завершение — конец марта</div>
              </div>
              <div id="xpFrame" class="sidebarFrame">
                <div>Сегодня: 45 / 50 XP</div>
                <div>ВСЕГО ЗАРАБОТАНО 4415 XP</div>
                <div>7 дней подряд</div>
              </div>
            </div>
            <div id="completedTasks">
              <div class="completedTasksDate">Сегодня</div>
              <div class="taskCompleted">Теорема косинусов 20 XP</div>
              <div class="taskCompleted">Суммы квадратов 25 XP</div>
              <div class="completedTasksDate">Вчера</div>
              <div class="taskCompleted">Старый урок 15 XP</div>
            </div>
          </div>
          <div id="progressPopup">
            <table>
              <tr><td>Прогресс</td><td>8% выполнено</td></tr>
              <tr><td>Осталось</td><td>6737 XP</td></tr>
              <tr><td>Дата начала</td><td>26 окт. 2026 г.</td></tr>
              <tr><td>Дата окончания</td><td>-</td></tr>
              <tr><td>Всего</td><td>4415 XP</td></tr>
              <tr><td>Темп</td><td>89 XP/день</td></tr>
            </table>
          </div>
          <div id="outlinePopup">
            <div class="relRow"><span>МАТЕМАТИЧЕСКИЕ ОСНОВЫ II</span><span>76%</span></div>
            <div class="relRow"><span>МАТЕМАТИЧЕСКИЕ ОСНОВЫ III</span><span>32%</span></div>
            <div class="chapRow">
              <div>1. Теория множеств (25 тем)</div>
              <div style="width:200px;"><div style="width:40%;"></div></div>
            </div>
            <div class="chapRow">
              <div>2. Логика (19 тем)</div>
              <div style="width:200px;"><div style="width:65%;"></div></div>
            </div>
          </div>
        </body>
        </html>
        """
        testWV.loadHTMLString(learnHTML, baseURL: URL(string: "https://mathacademy.com/learn")!)
        for _ in 0..<40 {
            if let ready = try? await testWV.evaluateJavaScript("document.readyState === 'complete' && Boolean(document.getElementById('courseFrame'))") as? Bool, ready {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let escapedCSS = darkCSS
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "${", with: "\\${")
        _ = try await testWV.evaluateJavaScript("""
        const s = document.createElement('style'); s.textContent = `\(escapedCSS)`; document.head.appendChild(s);
        window.__adInitialDark = true;
        """)
        _ = try await testWV.evaluateJavaScript(darkJS)
        try await Task.sleep(nanoseconds: 80_000_000)

        let rawPayload = try await testWV.evaluateJavaScript("window.__adParseProgress && window.__adParseProgress()") as? [String: Any]
        XCTAssertNotNil(rawPayload, "Passive /learn DOM parser must extract progress snapshot")
        let snap = StudyProgressSnapshot.fromPayload(rawPayload ?? [:])
        XCTAssertNotNil(snap)
        XCTAssertEqual(snap?.todayXP, 45)
        XCTAssertEqual(snap?.dailyGoalXP, 50)
        XCTAssertEqual(snap?.todayTasksCount, 2)
        XCTAssertEqual(snap?.streakDays, 7)
        XCTAssertEqual(snap?.courseName, "Математика для машинного обучения")
        XCTAssertEqual(snap?.coursePercent, 8)
        XCTAssertEqual(snap?.remainingXP, 6737)
        XCTAssertEqual(snap?.totalXP, 4415)
        XCTAssertEqual(snap?.paceText, "89 XP/день")
        XCTAssertEqual(snap?.estimatedCompletionText, "конец марта")
        XCTAssertEqual(snap?.relatedCourses.count, 2)
        XCTAssertEqual(snap?.chapters.count, 2)
        XCTAssertEqual(snap?.chapters.first?.progress ?? 0, 0.4, accuracy: 0.01)

        // 2. Verify narrow /learn hover popup re-anchors next to hovered #courseFrame instead of staying at desktop top=48px!
        _ = try await testWV.evaluateJavaScript("""
        (() => {
          const cf = document.getElementById('courseFrame');
          cf.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
          document.getElementById('progressPopup').style.display = 'block';
          window.__adReflow && window.__adReflow();
        })();
        """)
        try await Task.sleep(nanoseconds: 60_000_000)
        let popupMetrics = try await testWV.evaluateJavaScript("""
        (() => {
          const p = document.getElementById('progressPopup').getBoundingClientRect();
          const c = document.getElementById('courseFrame').getBoundingClientRect();
          return {
            marked: document.getElementById('progressPopup').getAttribute('data-ad-learn-popup') || '',
            popupBottom: p.bottom,
            popupTop: p.top,
            cardTop: c.top
          };
        })()
        """) as! [String: Any]
        XCTAssertEqual(popupMetrics["marked"] as? String, "1", "Narrow /learn hover popup must be re-anchored")
        let popupBottom = (popupMetrics["popupBottom"] as! NSNumber).doubleValue
        let cardTop = (popupMetrics["cardTop"] as! NSNumber).doubleValue
        XCTAssertLessThan(abs(cardTop - popupBottom), 36.0, "Re-anchored popup must sit right above hovered #courseFrame, not 400px higher!")

        // 3. Verify native top Liquid Glass progress pill updates & opens popover cleanly!
        settings.studyProgress = snap
        wc.updateStudyProgressUI(animated: false)
        XCTAssertEqual(wc.progressButton.attributedTitle.string, "45 / 50 XP")
        XCTAssertFalse(wc.topProgressGlassPill.isHidden)
        wc.toggleStudyProgressPopoverAction(wc.progressButton)
        wc.toggleStudyProgressPopoverAction(wc.progressButton)
    }

    // MARK: - 14. 500-Stroke Canvas Performance, Incremental Stamping, Delta Undo & Pixel Orientation

    func testHighDensityCanvasPerformanceAndPixelOrientation() throws {
        let win = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1440, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        defer { win.close() }

        let canvas = InfiniteCanvasView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        canvas.isDarkMode = true
        win.contentView = canvas
        canvas.layoutSubtreeIfNeeded()

        // 1. Pixel orientation check: draw a bright horizontal stroke near the TOP (y = 90 in flipped NSView coords)
        canvas.activeTool = .pen
        canvas.inkColor = .primary
        canvas.penWidth = 4.5
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 200, y: 900 - 90), modifierFlags: [], timestamp: 1.0, windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5)!
        let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 420, y: 900 - 90), modifierFlags: [], timestamp: 1.02, windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0.5)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 420, y: 900 - 90), modifierFlags: [], timestamp: 1.04, windowNumber: win.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0.5)!
        canvas.mouseDown(with: down)
        canvas.mouseDragged(with: drag)

        // Check LIVE stroke pixel position DURING drag (BEFORE mouseUp!) — must sit right under the pencil at y=90, NOT flipped at y=810!
        guard let liveRep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else {
            XCTFail("Failed to allocate live display bitmap")
            return
        }
        canvas.cacheDisplay(in: canvas.bounds, to: liveRep)
        let liveScaleY = CGFloat(liveRep.pixelsHigh) / canvas.bounds.height
        let liveScaleX = CGFloat(liveRep.pixelsWide) / canvas.bounds.width
        let liveSampleX = Int(310 * liveScaleX)
        let liveTopBandY = Int(90 * liveScaleY)
        let liveBotBandY = Int((900 - 90) * liveScaleY)
        var maxLiveTop: CGFloat = 0
        var maxLiveBot: CGFloat = 0
        for dy in -6...6 {
            if let cTop = liveRep.colorAt(x: liveSampleX, y: max(0, min(liveRep.pixelsHigh - 1, liveTopBandY + dy)))?.usingColorSpace(.sRGB) {
                maxLiveTop = max(maxLiveTop, cTop.redComponent)
            }
            if let cBot = liveRep.colorAt(x: liveSampleX, y: max(0, min(liveRep.pixelsHigh - 1, liveBotBandY + dy)))?.usingColorSpace(.sRGB) {
                maxLiveBot = max(maxLiveBot, cBot.redComponent)
            }
        }
        XCTAssertGreaterThan(maxLiveTop, 0.70, "LIVE stroke during drag must render directly under pointer at y=90 (got \(maxLiveTop))")
        XCTAssertLessThan(maxLiveBot, 0.30, "LIVE stroke during drag must NOT render mirrored at y=810 (got \(maxLiveBot))")

        canvas.mouseUp(with: up)
        XCTAssertEqual(canvas.document.strokes.count, 1)

        // Render via cacheDisplay and verify bright ink pixels appear near TOP (y ≈ 90), NOT flipped at bottom (y ≈ 810)!
        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else {
            XCTFail("Failed to allocate display bitmap")
            return
        }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        let scaleY = CGFloat(rep.pixelsHigh) / canvas.bounds.height
        let scaleX = CGFloat(rep.pixelsWide) / canvas.bounds.width
        let sampleX = Int(310 * scaleX)
        let topBandY = Int(90 * scaleY)
        let bottomMirrorY = Int((900 - 90) * scaleY)
        var maxTopLuma: CGFloat = 0
        var maxBottomLuma: CGFloat = 0
        for dy in -6...6 {
            if let cTop = rep.colorAt(x: sampleX, y: max(0, min(rep.pixelsHigh - 1, topBandY + dy)))?.usingColorSpace(.sRGB) {
                maxTopLuma = max(maxTopLuma, cTop.redComponent)
            }
            if let cBot = rep.colorAt(x: sampleX, y: max(0, min(rep.pixelsHigh - 1, bottomMirrorY + dy)))?.usingColorSpace(.sRGB) {
                maxBottomLuma = max(maxBottomLuma, cBot.redComponent)
            }
        }
        XCTAssertGreaterThan(maxTopLuma, 0.70, "Stroke drawn at top y=90 must render brightly at top (got \(maxTopLuma))")
        XCTAssertLessThan(maxBottomLuma, 0.30, "Stroke must NOT be upside-down at bottom y=810 (got \(maxBottomLuma))")

        // 2. Load 500 dense handwritten strokes (20 knots each) and benchmark full rebuild + O(1) pen-up stamp + delta undo!
        var doc = BoardDocument()
        for i in 0..<500 {
            let row = i / 25
            let col = i % 25
            let ox = Double(col * 52 - 620)
            let oy = Double(row * 38 - 380)
            var knots: [InkKnot] = []
            for k in 0..<20 {
                let t = Double(k) / 19.0
                knots.append(InkKnot(
                    x: t * 38.0,
                    y: sin(t * .pi * 2.5) * 10.0,
                    radius: 1.25,
                    corner: false
                ))
            }
            doc.strokes.append(InkStroke(origin: SIMD2<Double>(ox, oy), knots: knots, kind: .pen, color: .primary, baseWidth: 2.5))
        }

        let tLoad0 = CFAbsoluteTimeGetCurrent()
        canvas.loadDocument(doc)
        let fullRebuildMs = (CFAbsoluteTimeGetCurrent() - tLoad0) * 1000.0
        print(String(format: "[PerfCheck] 500-stroke full rebuild (Debug): %.2f ms", fullRebuildMs))

        // Measure 10 consecutive pen-up strokes on top of the 500-stroke board (O(1) incremental stamping!)
        var stampTimes: [Double] = []
        for s in 0..<10 {
            let yWin = CGFloat(700 - s * 18)
            let dEv = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 300, y: yWin), modifierFlags: [], timestamp: 2.0 + Double(s), windowNumber: win.windowNumber, context: nil, eventNumber: 10 + s * 3, clickCount: 1, pressure: 0.5)!
            let mEv = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 420, y: yWin - 10), modifierFlags: [], timestamp: 2.01 + Double(s), windowNumber: win.windowNumber, context: nil, eventNumber: 11 + s * 3, clickCount: 1, pressure: 0.5)!
            let uEv = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 460, y: yWin + 8), modifierFlags: [], timestamp: 2.02 + Double(s), windowNumber: win.windowNumber, context: nil, eventNumber: 12 + s * 3, clickCount: 1, pressure: 0.5)!
            canvas.mouseDown(with: dEv)
            canvas.mouseDragged(with: mEv)
            let tUp0 = CFAbsoluteTimeGetCurrent()
            canvas.mouseUp(with: uEv)
            stampTimes.append((CFAbsoluteTimeGetCurrent() - tUp0) * 1000.0)
        }
        let medianStampMs = stampTimes.sorted()[stampTimes.count / 2]
        print(String(format: "[PerfCheck] 500-stroke incremental pen-up stamp median (Debug): %.2f ms", medianStampMs))
        XCTAssertEqual(canvas.document.strokes.count, 510)
        // Previously 500 strokes took ~243-700 ms in Release! Even in Debug, incremental stamp must be < 15 ms!
        XCTAssertLessThan(medianStampMs, 15.0, "Incremental pen-up stamp on 500-stroke board must stay O(1) fast (got \(medianStampMs) ms)")

        // 3. Verify delta undo / redo preserves stroke count accurately!
        canvas.performUndo()
        XCTAssertEqual(canvas.document.strokes.count, 509)
        canvas.performRedo()
        XCTAssertEqual(canvas.document.strokes.count, 510)
    }
}
