import AcademyDeskCore
import XCTest

final class ExpressionEngineTests: XCTestCase {
    let engine = ExpressionEngine()

    func testExactRationalsAndPrecedence() {
        // -2^2 = -4
        if case .value(let v) = engine.evaluate("-2^2") {
            XCTAssertEqual(v.decimalString, "-4")
            XCTAssertNil(v.fractionString)
        } else {
            XCTFail("Expected -4")
        }

        // (-2)^2 = 4
        if case .value(let v) = engine.evaluate("(-2)^2") {
            XCTAssertEqual(v.decimalString, "4")
        } else {
            XCTFail("Expected 4")
        }

        // 2^-3 = 1/8 = 0.125
        if case .value(let v) = engine.evaluate("2^-3") {
            XCTAssertEqual(v.fractionString, "1/8")
            XCTAssertEqual(v.decimalString, "0.125")
        } else {
            XCTFail("Expected 1/8")
        }

        // Right-associative power: 2^3^2 = 512
        if case .value(let v) = engine.evaluate("2^3^2") {
            XCTAssertEqual(v.decimalString, "512")
        } else {
            XCTFail("Expected 512")
        }

        // Exact fraction arithmetic: 1/2 + 1/3 = 5/6
        if case .value(let v) = engine.evaluate("1/2 + 1/3") {
            XCTAssertEqual(v.fractionString, "5/6")
            XCTAssertEqual(v.doubleValue, 5.0 / 6.0, accuracy: 1e-12)
        } else {
            XCTFail("Expected 5/6")
        }

        // Finite decimal to fraction: 0.375 = 3/8
        if case .value(let v) = engine.evaluate("0.375") {
            XCTAssertEqual(v.fractionString, "3/8")
            XCTAssertEqual(v.decimalString, "0.375")
        } else {
            XCTFail("Expected 3/8")
        }
    }

    func testCombinatoricsAndFactorials() {
        if case .value(let v) = engine.evaluate("nCr(5, 2)") {
            XCTAssertEqual(v.decimalString, "10")
        } else {
            XCTFail("Expected 10")
        }

        if case .value(let v) = engine.evaluate("nPr(5, 2)") {
            XCTAssertEqual(v.decimalString, "20")
        } else {
            XCTFail("Expected 20")
        }

        if case .value(let v) = engine.evaluate("5!") {
            XCTAssertEqual(v.decimalString, "120")
        } else {
            XCTFail("Expected 120")
        }
    }

    func testTrigAndAngleModes() {
        if case .value(let v) = engine.evaluate("sin(pi/6)", angleMode: .radians) {
            XCTAssertEqual(v.doubleValue, 0.5, accuracy: 1e-12)
        } else {
            XCTFail("Expected 0.5 in radians")
        }

        if case .value(let v) = engine.evaluate("sin(30)", angleMode: .degrees) {
            XCTAssertEqual(v.doubleValue, 0.5, accuracy: 1e-12)
        } else {
            XCTFail("Expected 0.5 in degrees")
        }

        if case .value(let v) = engine.evaluate("2pi") {
            XCTAssertEqual(v.doubleValue, 2 * .pi, accuracy: 1e-12)
        } else {
            XCTFail("Expected 2*pi")
        }
    }

    func testIncompleteAndErrorsDoNotCrash() {
        XCTAssertEqual(engine.evaluate(""), .empty)
        XCTAssertEqual(engine.evaluate("2+"), .incomplete)
        XCTAssertEqual(engine.evaluate("sin("), .incomplete)
        XCTAssertEqual(engine.evaluate("(3+4"), .incomplete)

        if case .error = engine.evaluate("1/0") {
            // ok
        } else {
            XCTFail("Expected division by zero error")
        }

        if case .error = engine.evaluate("ln(-5)") {
            // ok
        } else {
            XCTFail("Expected domain error for ln(-5)")
        }

        // Regression tests for Int64 overflow safety & lgamma cancellation protection (Codex Review #5)
        if case .error = engine.evaluate("nCr(10^20, 2)") {
            // ok - rejects huge n instead of trapping Int64 or returning bogus 1.0 from lgamma cancellation
        } else {
            XCTFail("Expected safe domain/overflow error for nCr(10^20, 2)")
        }

        if case .error = engine.evaluate("nCr(10^200, 10^100)") {
            // ok
        } else {
            XCTFail("Expected overflow error for gigantic nCr(10^200, 10^100)")
        }

        if case .value(let sq) = engine.evaluate("sqrt(9223372036854775807)") {
            XCTAssertTrue(sq.doubleValue.isFinite)
            XCTAssertGreaterThan(sq.doubleValue, 3e9)
        } else {
            XCTFail("Expected finite sqrt(Int64.max) without Int64 overflow")
        }

        if case .value(let hugePow) = engine.evaluate("2^(-999999999999999999)") {
            XCTAssertEqual(hugePow.doubleValue, 0.0, accuracy: 1e-15)
        } else if case .error = engine.evaluate("2^(-999999999999999999)") {
            // Also acceptable - must never trap
        }
    }
}
