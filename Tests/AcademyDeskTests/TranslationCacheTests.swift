import AcademyDeskCore
import XCTest

final class TranslationCacheTests: XCTestCase {
    func testSQLiteRoundTripAndInvalidation() throws {
        let base = ProcessInfo.processInfo.environment["ACADEMYDESK_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("academydesk-test-\(UUID().uuidString)", isDirectory: true)
        let dbURL = dir.appendingPathComponent("test.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = try TranslationCache(databaseURL: dbURL)
        let k1 = TranslationCache.makeKey(model: "deepseek-chat", lang: "русский", source: "Find the <x i=\"0\"></x>.")
        let k2 = TranslationCache.makeKey(model: "deepseek-chat", lang: "русский", source: "Compute <x i=\"0\"></x>.")

        cache.set([k1: "Найдите <x i=\"0\"></x>.", k2: "Вычислите <x i=\"0\"></x>."])
        XCTAssertEqual(cache.count(), 2)

        let loaded = cache.get(keys: [k1, k2])
        XCTAssertEqual(loaded[k1], "Найдите <x i=\"0\"></x>.")
        XCTAssertEqual(loaded[k2], "Вычислите <x i=\"0\"></x>.")

        cache.remove(keys: [k1])
        XCTAssertEqual(cache.count(), 1)
        XCTAssertNil(cache.get(keys: [k1])[k1])

        cache.clearAll()
        XCTAssertEqual(cache.count(), 0)
    }

    func testDeepSeekJSONParsingWithLatexBackslashes() throws {
        let raw = #"{"0":"Рассмотрим \mathbb{R}^n и \frac{1}{2}."}"#
        let parsed = try DeepSeekClient.parseJSONObject(raw)
        XCTAssertEqual(parsed["0"], #"Рассмотрим \mathbb{R}^n и \frac{1}{2}."#)

        // Valid JSON newline escape must be preserved as an actual newline, NOT mangled into \\n
        let validNewline = "{\"0\":\"Первая строка\\nВторая строка\"}"
        let parsedNewline = try DeepSeekClient.parseJSONObject(validNewline)
        XCTAssertEqual(parsedNewline["0"], "Первая строка\nВторая строка")
    }
}
