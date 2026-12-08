import AcademyDeskCore
import CoreGraphics
import simd
import XCTest

final class BoardLibraryStoreTests: XCTestCase {
    private func makeTempDir(_ label: String) -> URL {
        let base = ProcessInfo.processInfo.environment["ACADEMYDESK_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("ad-store-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeTestImage() -> CGImage {
        let ctx = CGContext(
            data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        return ctx.makeImage()!
    }

    func testPinnedFormulaAndLessonWithSameNameStayDistinct() throws {
        let dir = makeTempDir("pinned")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let formula = try store.ensureFormulaReference()
        XCTAssertEqual(formula.role, .formulaReference)
        XCTAssertEqual(formula.title, "Формулы")

        // Repeated call returns the exact same pinned UUID
        let formulaAgain = try store.ensureFormulaReference()
        XCTAssertEqual(formulaAgain.id, formula.id)

        // Regular lesson named "Формулы" must remain a normal .lesson!
        let lesson = try store.createLesson(title: "Формулы")
        XCTAssertEqual(lesson.role, .lesson)
        XCTAssertNotEqual(lesson.id, formula.id)

        let entries = try store.listEntries()
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first?.id, formula.id, "Pinned Formula Reference must sort first")
    }

    func testCreateThirteenDailyLessonsWithDuplicatesAndSpecialChars() throws {
        let dir = makeTempDir("daily13")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let titles = [
            "Формула полной вероятности",
            "Формула полной вероятности",
            "Формула полной вероятности",
            "Eigenvalues / Eigenvectors: Intro",
            "MathAcademy",
            "",
            "Производная x^2 + sin(x)",
            "Ёмкость и интегралы",
            "Матрицы: A⁻¹ · B",
            "Bayes' Theorem",
            "Chain Rule",
            "Jacobian Determinant",
            "Gradient Descent"
        ]

        var createdIDs = Set<UUID>()
        var createdURLs = Set<URL>()
        for t in titles {
            let entry = try store.createLesson(title: t)
            createdIDs.insert(entry.id)
            createdURLs.insert(entry.url)
            let doc = try store.openDocument(at: entry.url)
            XCTAssertEqual(doc.formatVersion, 2)
        }
        XCTAssertEqual(createdIDs.count, 13)
        XCTAssertEqual(createdURLs.count, 13)

        let all = try store.listEntries()
        XCTAssertEqual(all.count, 13)

        // Verify е/ё search works!
        let yoHits = BoardLibraryStore.filterEntries(all, query: "емкость")
        XCTAssertEqual(yoHits.count, 1)
        XCTAssertEqual(yoHits.first?.title, "Ёмкость и интегралы")
    }

    func testRenameAssetsAndCorruptDocumentProtection() throws {
        let dir = makeTempDir("assets")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        let lesson = try store.createLesson(title: "Старое имя")

        let pngName = try store.savePNGAsset(makeTestImage(), in: lesson.url)
        var doc = try store.openDocument(at: lesson.url)
        doc.images.append(ImageCard(assetFilename: pngName, frame: CGRect(x: 10, y: 20, width: 100, height: 80)))
        try store.saveDocument(doc, to: lesson.url)

        // Rename preserves UUID and portable PNG asset inside package
        let renamed = try store.rename(lesson, to: "Новое имя урока")
        XCTAssertEqual(renamed.id, lesson.id)
        XCTAssertEqual(renamed.title, "Новое имя урока")
        XCTAssertNotNil(store.loadPNGAsset(pngName, in: renamed.url))

        // Corrupt document throws and never silently overwrites
        let badBytes = Data("NOT A VALID PLIST".utf8)
        let docURL = renamed.url.appendingPathComponent("document.plist")
        try badBytes.write(to: docURL)
        XCTAssertThrowsError(try store.openDocument(at: renamed.url))
        let stillBad = try Data(contentsOf: docURL)
        XCTAssertEqual(stillBad, badBytes, "Corrupt file must never be silently overwritten")

        // Saving a PNG asset into a deleted/nonexistent package must throw instead of recreating an orphan folder
        let missingPkg = dir.appendingPathComponent("deleted-ghost.board", isDirectory: true)
        XCTAssertThrowsError(try store.savePNGAsset(makeTestImage(), in: missingPkg))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingPkg.path))
    }

    func testThreeHundredBoardsListFastWithoutDecoding() throws {
        let dir = makeTempDir("perf300")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try BoardLibraryStore(rootURL: dir)
        _ = try store.ensureFormulaReference()
        for i in 1...300 {
            _ = try store.createLesson(title: "Урок \(i) — Матан")
        }

        let start = CFAbsoluteTimeGetCurrent()
        let listed = try store.listEntries()
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(listed.count, 301)
        XCTAssertEqual(listed.first?.role, .formulaReference)
        XCTAssertLessThan(elapsed, 1.5, "Listing 300+ board packages should be sub-second")

        let hits = BoardLibraryStore.filterEntries(listed, query: "урок 257")
        XCTAssertEqual(hits.count, 1)
    }

    func testLegacyBoardsV2MigrationIsSafeAndIdempotent() throws {
        let legacyDir = makeTempDir("legacy")
        let targetDir = makeTempDir("migrated")
        let journalURL = makeTempDir("journal").appendingPathComponent("journal.json")
        defer {
            try? FileManager.default.removeItem(at: legacyDir)
            try? FileManager.default.removeItem(at: targetDir)
            try? FileManager.default.removeItem(at: journalURL.deletingLastPathComponent())
        }

        // Seed legacy BoardsV2 with 1 board + 1 PNG asset
        let legacyID = UUID()
        let legacyAssets = legacyDir.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyAssets, withIntermediateDirectories: true)
        let storeHelper = try BoardLibraryStore(rootURL: legacyDir)
        let tmpPkg = legacyDir.appendingPathComponent("tmp.board", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpPkg, withIntermediateDirectories: true)
        let pngName = try storeHelper.savePNGAsset(makeTestImage(), in: tmpPkg)
        try FileManager.default.moveItem(
            at: tmpPkg.appendingPathComponent("Assets/\(pngName)"),
            to: legacyAssets.appendingPathComponent(pngName)
        )
        try FileManager.default.removeItem(at: tmpPkg)

        var legacyDoc = BoardDocument()
        legacyDoc.strokes = [InkStroke(origin: .zero, knots: [InkKnot(x: 0, y: 0, radius: 2)])]
        legacyDoc.images = [ImageCard(assetFilename: pngName, frame: CGRect(x: 0, y: 0, width: 60, height: 40))]
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        try enc.encode(legacyDoc).write(to: legacyDir.appendingPathComponent("\(legacyID.uuidString).board"))

        struct LegacyMeta: Codable { let id: UUID; let title: String; let updatedAt: Date }
        let idxData = try JSONEncoder().encode([LegacyMeta(id: legacyID, title: "Интегралы", updatedAt: Date())])
        try idxData.write(to: legacyDir.appendingPathComponent("index.json"))

        let targetStore = try BoardLibraryStore(rootURL: targetDir)
        let count1 = targetStore.migrateLegacyBoardsIfNeeded(legacyDirectory: legacyDir, journalURL: journalURL)
        XCTAssertEqual(count1, 1)

        let entries = try targetStore.listEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].id, legacyID)
        XCTAssertEqual(entries[0].title, "Интегралы")
        XCTAssertNotNil(targetStore.loadPNGAsset(pngName, in: entries[0].url))

        // Delete migrated board and run migration again -> must NOT resurrect!
        try FileManager.default.removeItem(at: entries[0].url)
        let count2 = targetStore.migrateLegacyBoardsIfNeeded(legacyDirectory: legacyDir, journalURL: journalURL)
        XCTAssertEqual(count2, 0)
        XCTAssertEqual(try targetStore.listEntries().count, 0)
    }
}
