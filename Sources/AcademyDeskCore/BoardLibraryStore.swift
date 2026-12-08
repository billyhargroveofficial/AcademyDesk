import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum BoardRole: String, Codable, Equatable, Sendable {
    case lesson
    case formulaReference
}

public struct BoardPackageManifest: Codable, Equatable, Sendable {
    public var packageVersion: Int
    public var id: UUID
    public var role: BoardRole
    public var createdAt: Date
    public var lessonDay: String?       // "YYYY-MM-DD" in local timezone for lessons
    public var originLegacyID: UUID?

    public init(
        packageVersion: Int = 1,
        id: UUID = UUID(),
        role: BoardRole = .lesson,
        createdAt: Date = Date(),
        lessonDay: String? = nil,
        originLegacyID: UUID? = nil
    ) {
        self.packageVersion = packageVersion
        self.id = id
        self.role = role
        self.createdAt = createdAt
        self.lessonDay = lessonDay
        self.originLegacyID = originLegacyID
    }
}

public struct BoardEntry: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let title: String
    public let role: BoardRole
    public let lessonDay: String?
    public let createdAt: Date
    public let modifiedAt: Date

    public init(
        id: UUID,
        url: URL,
        title: String,
        role: BoardRole,
        lessonDay: String?,
        createdAt: Date,
        modifiedAt: Date
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.role = role
        self.lessonDay = lessonDay
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public var isFormulaReference: Bool { role == .formulaReference }
}

public enum BoardLibraryError: LocalizedError {
    case corruptDocument(URL, String)
    case invalidAssetName(String)
    case cannotCreateDirectory(URL)
    case cannotWriteAsset(URL)

    public var errorDescription: String? {
        switch self {
        case .corruptDocument(let url, let detail):
            return "Не удалось открыть доску «\(url.lastPathComponent)»: \(detail)"
        case .invalidAssetName(let name):
            return "Некорректное имя вложения: \(name)"
        case .cannotCreateDirectory(let url):
            return "Не удалось создать папку: \(url.path)"
        case .cannotWriteAsset(let url):
            return "Не удалось сохранить изображение: \(url.lastPathComponent)"
        }
    }
}

/// Manages self-contained `.board` document packages in a user-visible folder (default `~/Documents/AcademyDesk/`).
/// - Zero-decode fast listing (reads only top-level `.board` entries + tiny `manifest.json` + `document.plist` mtime).
/// - Safe atomic writes: never overwrites an existing file with an empty board on decode failure.
/// - Portable per-board `Assets/` subfolder so copying/renaming/backing up a `.board` package in Finder keeps all snipped images!
public final class BoardLibraryStore: @unchecked Sendable {
    public let rootURL: URL
    private let fm = FileManager.default
    private let queue = DispatchQueue(label: "local.billy.academydesk.boardstore")

    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    public init(rootURL: URL) throws {
        self.rootURL = rootURL
        do {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        } catch {
            throw BoardLibraryError.cannotCreateDirectory(rootURL)
        }
    }

    public static func defaultRootURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("AcademyDesk", isDirectory: true)
    }

    // MARK: - Fast Zero-Decode Listing

    public func listEntries() throws -> [BoardEntry] {
        try queue.sync {
            try listEntriesLocked()
        }
    }

    private func listEntriesLocked() throws -> [BoardEntry] {
        let urls = try fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        )

        var entries: [BoardEntry] = []
        entries.reserveCapacity(urls.count)

        for url in urls where url.pathExtension.lowercased() == "board" {
            let rv = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey])
            guard rv?.isDirectory == true else { continue }
            if let entry = readEntryMetadataLocked(at: url, resourceValues: rv) {
                entries.append(entry)
            }
        }

        // Pinned formula reference first, then lessons sorted newest-modified first
        entries.sort { a, b in
            if a.isFormulaReference != b.isFormulaReference {
                return a.isFormulaReference
            }
            if a.modifiedAt != b.modifiedAt {
                return a.modifiedAt > b.modifiedAt
            }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        return entries
    }

    private func readEntryMetadataLocked(at packageURL: URL, resourceValues: URLResourceValues? = nil) -> BoardEntry? {
        let manifestURL = packageURL.appendingPathComponent("manifest.json")
        let docURL = packageURL.appendingPathComponent("document.plist")

        let manifest: BoardPackageManifest
        if let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode(BoardPackageManifest.self, from: data) {
            manifest = decoded
        } else {
            // Package without manifest (e.g. manually created) — infer cleanly
            let created = resourceValues?.creationDate ?? Date()
            let inferredDay = Self.extractDayPrefix(from: packageURL.deletingPathExtension().lastPathComponent)
                ?? Self.dayFormatter.string(from: created)
            manifest = BoardPackageManifest(
                id: UUID(),
                role: .lesson,
                createdAt: created,
                lessonDay: inferredDay
            )
        }

        // Prefer document.plist modification date since editing a file inside a package doesn't always bump folder mtime
        let docAttrs = try? fm.attributesOfItem(atPath: docURL.path)
        let modDate = (docAttrs?[.modificationDate] as? Date)
            ?? resourceValues?.contentModificationDate
            ?? manifest.createdAt

        let rawStem = packageURL.deletingPathExtension().lastPathComponent
        let cleanTitle = manifest.role == .formulaReference
            ? rawStem
            : Self.stripDayPrefix(from: rawStem)

        return BoardEntry(
            id: manifest.id,
            url: packageURL,
            title: cleanTitle.isEmpty ? "Черновик" : cleanTitle,
            role: manifest.role,
            lessonDay: manifest.lessonDay ?? Self.extractDayPrefix(from: rawStem),
            createdAt: manifest.createdAt,
            modifiedAt: modDate
        )
    }

    // MARK: - Search (Case-Insensitive, е/ё Tolerant, Matches Title & Date)

    public static func filterEntries(_ entries: [BoardEntry], query: String) -> [BoardEntry] {
        let trimmed = normalizeSearch(query)
        guard !trimmed.isEmpty else { return entries }
        let terms = trimmed.split(separator: " ").map(String.init)
        return entries.filter { entry in
            let haystack = normalizeSearch("\(entry.title) \(entry.lessonDay ?? "")")
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    private static func normalizeSearch(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
    }

    // MARK: - Ensure Pinned Formula Reference

    public func ensureFormulaReference(defaultGrid: CanvasGridStyle = .dots) throws -> BoardEntry {
        try queue.sync {
            let entries = try listEntriesLocked()
            if let existing = entries.first(where: { $0.role == .formulaReference }) {
                return existing
            }
            let manifest = BoardPackageManifest(
                id: UUID(),
                role: .formulaReference,
                createdAt: Date(),
                lessonDay: nil
            )
            var doc = BoardDocument()
            doc.gridStyle = defaultGrid
            return try createPackageLocked(baseStem: "Формулы", manifest: manifest, document: doc)
        }
    }

    // MARK: - Create New Lesson Package

    public func createLesson(
        title: String,
        day: Date = Date(),
        grid: CanvasGridStyle = .dots,
        originLegacyID: UUID? = nil,
        forcedID: UUID? = nil,
        initialDocument: BoardDocument? = nil
    ) throws -> BoardEntry {
        try queue.sync {
            let sanitizedTitle = Self.sanitizeTitle(title)
            let dayStr = Self.dayFormatter.string(from: day)
            let baseStem = "\(dayStr) — \(sanitizedTitle)"
            let manifest = BoardPackageManifest(
                id: forcedID ?? UUID(),
                role: .lesson,
                createdAt: day,
                lessonDay: dayStr,
                originLegacyID: originLegacyID
            )
            var doc = initialDocument ?? BoardDocument()
            if initialDocument == nil {
                doc.gridStyle = grid
            }
            return try createPackageLocked(baseStem: baseStem, manifest: manifest, document: doc)
        }
    }

    private func createPackageLocked(
        baseStem: String,
        manifest: BoardPackageManifest,
        document: BoardDocument,
        copyAssetsFrom sourceAssetsDir: URL? = nil
    ) throws -> BoardEntry {
        // Build completely inside a hidden staging dir on the same volume, then publish atomically!
        let stageURL = rootURL.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stageURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stageURL) }

        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: stageURL.appendingPathComponent("manifest.json"), options: .atomic)

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let docData = try encoder.encode(document)
        try docData.write(to: stageURL.appendingPathComponent("document.plist"), options: .atomic)

        if let sourceAssetsDir, !document.images.isEmpty {
            let dstAssets = stageURL.appendingPathComponent("Assets", isDirectory: true)
            try fm.createDirectory(at: dstAssets, withIntermediateDirectories: true)
            for img in document.images where isSafeAssetFilename(img.assetFilename) {
                let src = sourceAssetsDir.appendingPathComponent(img.assetFilename)
                let dst = dstAssets.appendingPathComponent(img.assetFilename)
                if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                    try fm.copyItem(at: src, to: dst)
                }
            }
        }

        // Pick unique target filename cleanly (atomic collision avoidance)
        let targetURL = try publishUniquePackageLocked(from: stageURL, baseStem: baseStem)
        return readEntryMetadataLocked(at: targetURL) ?? BoardEntry(
            id: manifest.id,
            url: targetURL,
            title: manifest.role == .formulaReference ? baseStem : Self.stripDayPrefix(from: baseStem),
            role: manifest.role,
            lessonDay: manifest.lessonDay,
            createdAt: manifest.createdAt,
            modifiedAt: Date()
        )
    }

    private func publishUniquePackageLocked(from stageURL: URL, baseStem: String) throws -> URL {
        let clampedStem = Self.clampUTF8Bytes(baseStem, maxBytes: 180)
        for attempt in 1...500 {
            let filename = (attempt == 1) ? "\(clampedStem).board" : "\(clampedStem) (\(attempt)).board"
            let dest = rootURL.appendingPathComponent(filename, isDirectory: true)
            if fm.fileExists(atPath: dest.path) { continue }
            do {
                try fm.moveItem(at: stageURL, to: dest)
                return dest
            } catch {
                if fm.fileExists(atPath: dest.path) { continue }
                throw error
            }
        }
        let fallback = rootURL.appendingPathComponent("\(clampedStem) \(UUID().uuidString.prefix(6)).board", isDirectory: true)
        try fm.moveItem(at: stageURL, to: fallback)
        return fallback
    }

    // MARK: - Open, Save, Rename, Trash

    public func openDocument(at packageURL: URL) throws -> BoardDocument {
        try queue.sync {
            let docURL = packageURL.appendingPathComponent("document.plist")
            do {
                let data = try Data(contentsOf: docURL)
                var doc = try PropertyListDecoder().decode(BoardDocument.self, from: data)
                guard doc.camera.zoom.isFinite,
                      doc.camera.center.x.isFinite,
                      doc.camera.center.y.isFinite else {
                    throw BoardLibraryError.corruptDocument(packageURL, "Некорректные координаты камеры")
                }
                doc.camera.zoom = max(CanvasCamera.minZoom, min(CanvasCamera.maxZoom, doc.camera.zoom))
                return doc
            } catch let err as BoardLibraryError {
                throw err
            } catch {
                throw BoardLibraryError.corruptDocument(packageURL, error.localizedDescription)
            }
        }
    }

    public func entry(at packageURL: URL) -> BoardEntry? {
        queue.sync {
            readEntryMetadataLocked(at: packageURL)
        }
    }

    public func saveDocument(_ document: BoardDocument, to packageURL: URL) throws {
        try queue.sync {
            let docURL = packageURL.appendingPathComponent("document.plist")
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(document)
            try data.write(to: docURL, options: .atomic)
        }
    }

    public func rename(_ entry: BoardEntry, to newTitle: String) throws -> BoardEntry {
        try queue.sync {
            let sanitized = Self.sanitizeTitle(newTitle)
            let stem: String
            if entry.isFormulaReference {
                stem = sanitized
            } else if let day = entry.lessonDay, !day.isEmpty {
                stem = "\(day) — \(sanitized)"
            } else {
                stem = sanitized
            }

            let clamped = Self.clampUTF8Bytes(stem, maxBytes: 180)
            let desired = rootURL.appendingPathComponent("\(clamped).board", isDirectory: true)
            if desired.standardizedFileURL == entry.url.standardizedFileURL {
                return readEntryMetadataLocked(at: entry.url) ?? entry
            }

            var target = desired
            if fm.fileExists(atPath: target.path) {
                for n in 2...500 {
                    let cand = rootURL.appendingPathComponent("\(clamped) (\(n)).board", isDirectory: true)
                    if !fm.fileExists(atPath: cand.path) {
                        target = cand
                        break
                    }
                }
            }
            try fm.moveItem(at: entry.url, to: target)
            return readEntryMetadataLocked(at: target) ?? entry
        }
    }

    public func trash(_ entry: BoardEntry) throws {
        try queue.sync {
            var resulting: NSURL?
            try fm.trashItem(at: entry.url, resultingItemURL: &resulting)
        }
    }

    // MARK: - Per-Package PNG Assets (Safe Single-Filename Containment)

    public func savePNGAsset(_ image: CGImage, in packageURL: URL) throws -> String {
        try queue.sync {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: packageURL.path, isDirectory: &isDir), isDir.boolValue else {
                throw BoardLibraryError.cannotWriteAsset(packageURL)
            }
            let assetsDir = packageURL.appendingPathComponent("Assets", isDirectory: true)
            try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)

            let filename = "\(UUID().uuidString).png"
            let tmpURL = assetsDir.appendingPathComponent(".tmp-\(filename)")
            let finalURL = assetsDir.appendingPathComponent(filename)

            guard let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw BoardLibraryError.cannotWriteAsset(finalURL)
            }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else {
                try? fm.removeItem(at: tmpURL)
                throw BoardLibraryError.cannotWriteAsset(finalURL)
            }
            try fm.moveItem(at: tmpURL, to: finalURL)
            return filename
        }
    }

    public func loadPNGAsset(_ filename: String, in packageURL: URL) -> CGImage? {
        queue.sync {
            guard isSafeAssetFilename(filename) else { return nil }
            let url = packageURL.appendingPathComponent("Assets", isDirectory: true).appendingPathComponent(filename)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
    }

    private func isSafeAssetFilename(_ name: String) -> Bool {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains(".."), !name.hasPrefix(".") else {
            return false
        }
        return true
    }

    // MARK: - Safe One-Time Migration from Legacy BoardsV2

    private struct LegacyMeta: Codable {
        let id: UUID
        let title: String
        let updatedAt: Date
    }

    private struct MigrationJournal: Codable {
        var migratedLegacyIDs: Set<UUID> = []
    }

    /// Safely copies legacy BoardsV2 `.board` files and referenced PNGs into this folder library once.
    /// Originals in `BoardsV2` are left untouched; deleted migrated boards are NOT re-imported.
    @discardableResult
    public func migrateLegacyBoardsIfNeeded(legacyDirectory: URL, journalURL: URL) -> Int {
        queue.sync {
            guard fm.fileExists(atPath: legacyDirectory.path) else { return 0 }

            var journal = (try? Data(contentsOf: journalURL))
                .flatMap { try? JSONDecoder().decode(MigrationJournal.self, from: $0) }
                ?? MigrationJournal()

            // Also scan existing packages for originLegacyID in case a previous run was interrupted before writing journal
            if let existing = try? listEntriesLocked() {
                for entry in existing {
                    let mURL = entry.url.appendingPathComponent("manifest.json")
                    if let data = try? Data(contentsOf: mURL),
                       let m = try? JSONDecoder().decode(BoardPackageManifest.self, from: data),
                       let origID = m.originLegacyID {
                        journal.migratedLegacyIDs.insert(origID)
                    }
                }
            }

            let legacyIndexURL = legacyDirectory.appendingPathComponent("index.json")
            let indexed = (try? Data(contentsOf: legacyIndexURL))
                .flatMap { try? JSONDecoder().decode([LegacyMeta].self, from: $0) }
                ?? []

            let legacyAssetsDir = legacyDirectory.appendingPathComponent("Assets", isDirectory: true)
            var migratedCount = 0

            for meta in indexed {
                if journal.migratedLegacyIDs.contains(meta.id) { continue }
                let legacyFile = legacyDirectory.appendingPathComponent("\(meta.id.uuidString).board")
                guard fm.fileExists(atPath: legacyFile.path),
                      let rawDoc = try? Data(contentsOf: legacyFile),
                      let decodedDoc = try? PropertyListDecoder().decode(BoardDocument.self, from: rawDoc) else {
                    continue
                }
                // Skip completely empty default scratchpads during migration
                if decodedDoc.strokes.isEmpty && decodedDoc.images.isEmpty && meta.title == "Черновик 1" {
                    journal.migratedLegacyIDs.insert(meta.id)
                    continue
                }

                let attrs = try? fm.attributesOfItem(atPath: legacyFile.path)
                let day = (attrs?[.creationDate] as? Date) ?? meta.updatedAt
                let dayStr = Self.dayFormatter.string(from: day)
                let baseStem = "\(dayStr) — \(Self.sanitizeTitle(meta.title))"
                let manifest = BoardPackageManifest(
                    id: meta.id,
                    role: .lesson,
                    createdAt: day,
                    lessonDay: dayStr,
                    originLegacyID: meta.id
                )

                do {
                    _ = try createPackageLocked(
                        baseStem: baseStem,
                        manifest: manifest,
                        document: decodedDoc,
                        copyAssetsFrom: legacyAssetsDir
                    )
                    journal.migratedLegacyIDs.insert(meta.id)
                    migratedCount += 1
                } catch {
                    continue
                }
            }

            if let jData = try? JSONEncoder().encode(journal) {
                try? fm.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? jData.write(to: journalURL, options: .atomic)
            }
            return migratedCount
        }
    }

    // MARK: - Filename Sanitization Helpers

    public static func sanitizeTitle(_ raw: String) -> String {
        let normalized = raw.precomposedStringWithCanonicalMapping
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let replaced = normalized.unicodeScalars.map { forbidden.contains($0) ? " " : String($0) }.joined()
        let collapsed = replaced
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        if collapsed.isEmpty || collapsed.caseInsensitiveCompare("MathAcademy") == .orderedSame || collapsed.caseInsensitiveCompare("Math Academy") == .orderedSame {
            return "Черновик"
        }
        return collapsed
    }

    private static func extractDayPrefix(from stem: String) -> String? {
        guard stem.count >= 10 else { return nil }
        let prefix = String(stem.prefix(10))
        return dayFormatter.date(from: prefix) != nil ? prefix : nil
    }

    private static func stripDayPrefix(from stem: String) -> String {
        guard extractDayPrefix(from: stem) != nil else { return stem }
        let rest = String(stem.dropFirst(10)).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("—") || rest.hasPrefix("-") {
            return String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return rest.isEmpty ? stem : rest
    }

    private static func clampUTF8Bytes(_ text: String, maxBytes: Int) -> String {
        if text.utf8.count <= maxBytes { return text }
        var out = ""
        var bytes = 0
        for ch in text {
            let cBytes = String(ch).utf8.count
            if bytes + cBytes > maxBytes { break }
            out.append(ch)
            bytes += cBytes
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }
}
