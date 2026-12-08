import CryptoKit
import Foundation
import SQLite3

public final class TranslationCache: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.billy.academydesk.translationcache")
    private var db: OpaquePointer?

    public init(databaseURL: URL) throws {
        let dir = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite open error"
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "TranslationCache", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        self.db = handle

        let createSQL = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS translations (
            cache_key TEXT PRIMARY KEY,
            translated TEXT NOT NULL,
            updated_at REAL NOT NULL
        );
        """
        if sqlite3_exec(handle, createSQL, nil, nil, nil) != SQLITE_OK {
            let msg = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle)
            self.db = nil
            throw NSError(domain: "TranslationCache", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public static func makeKey(provider: String = "deepseek", model: String, lang: String, source: String) -> String {
        let digest = SHA256.hash(data: Data(source.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "v2:\(provider):\(model):\(lang):\(hex)"
    }

    public func get(keys: [String]) -> [String: String] {
        guard !keys.isEmpty else { return [:] }
        return queue.sync {
            guard let db else { return [:] }
            var result: [String: String] = [:]
            let sql = "SELECT translated FROM translations WHERE cache_key = ?1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
            defer { sqlite3_finalize(stmt) }

            for key in keys {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                _ = key.withCString { cstr in
                    sqlite3_bind_text(stmt, 1, cstr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
                if sqlite3_step(stmt) == SQLITE_ROW, let cText = sqlite3_column_text(stmt, 0) {
                    result[key] = String(cString: cText)
                }
            }
            return result
        }
    }

    public func set(_ items: [String: String]) {
        guard !items.isEmpty else { return }
        queue.sync {
            guard let db else { return }
            let now = Date().timeIntervalSince1970
            sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)
            let sql = """
            INSERT INTO translations (cache_key, translated, updated_at)
            VALUES (?1, ?2, ?3)
            ON CONFLICT(cache_key) DO UPDATE SET translated = excluded.translated, updated_at = excluded.updated_at;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                for (k, v) in items {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    _ = k.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
                    _ = v.withCString { sqlite3_bind_text(stmt, 2, $0, -1, transient) }
                    sqlite3_bind_double(stmt, 3, now)
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }
            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    public func remove(keys: [String]) {
        guard !keys.isEmpty else { return }
        queue.sync {
            guard let db else { return }
            let sql = "DELETE FROM translations WHERE cache_key = ?1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for key in keys {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                _ = key.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
                sqlite3_step(stmt)
            }
        }
    }

    public func clearAll() {
        queue.sync {
            guard let db else { return }
            sqlite3_exec(db, "DELETE FROM translations;", nil, nil, nil)
        }
    }

    public func count() -> Int {
        queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM translations;", -1, &stmt, nil) == SQLITE_OK, let stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int64(stmt, 0))
            }
            return 0
        }
    }
}
