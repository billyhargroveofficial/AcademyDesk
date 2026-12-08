import Foundation

public enum AngleMode: String, Sendable, Codable, CaseIterable {
    case radians = "Rad"
    case degrees = "Deg"
}

public struct Rational: Equatable, Sendable {
    public let num: Int64
    public let den: Int64

    public init?(num: Int64, den: Int64) {
        guard den != 0 else { return nil }
        if num == 0 {
            self.num = 0
            self.den = 1
            return
        }
        var n = num
        var d = den
        if d < 0 {
            guard n != Int64.min, d != Int64.min else { return nil }
            n = -n
            d = -d
        }
        let g = Self.gcd(n, d)
        self.num = n / g
        self.den = d / g
    }

    public var doubleValue: Double {
        Double(num) / Double(den)
    }

    public var isInteger: Bool {
        den == 1
    }

    public var formatted: String {
        den == 1 ? "\(num)" : "\(num)/\(den)"
    }

    public static func fromDecimalString(_ text: String) -> Rational? {
        let s = text.trimmingCharacters(in: .whitespaces)
        if s.contains("e") || s.contains("E") { return nil }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let intPart = parts[0].isEmpty ? "0" : String(parts[0])
        let fracPart = parts.count == 2 ? String(parts[1]) : ""
        guard fracPart.count <= 12 else { return nil }
        let combined = intPart + fracPart
        guard let num = Int64(combined) else { return nil }
        var den: Int64 = 1
        for _ in 0..<fracPart.count {
            let (next, ov) = den.multipliedReportingOverflow(by: 10)
            if ov { return nil }
            den = next
        }
        return Rational(num: num, den: den)
    }

    public static func add(_ a: Rational, _ b: Rational) -> Rational? {
        let (ad, ov1) = a.num.multipliedReportingOverflow(by: b.den)
        let (bc, ov2) = b.num.multipliedReportingOverflow(by: a.den)
        let (den, ov3) = a.den.multipliedReportingOverflow(by: b.den)
        guard !ov1, !ov2, !ov3 else { return nil }
        let (num, ov4) = ad.addingReportingOverflow(bc)
        guard !ov4 else { return nil }
        return Rational(num: num, den: den)
    }

    public static func sub(_ a: Rational, _ b: Rational) -> Rational? {
        guard b.num != Int64.min, let negB = Rational(num: -b.num, den: b.den) else { return nil }
        return add(a, negB)
    }

    public static func mul(_ a: Rational, _ b: Rational) -> Rational? {
        let g1 = gcd(a.num, b.den)
        let g2 = gcd(b.num, a.den)
        let (num, ov1) = (a.num / g1).multipliedReportingOverflow(by: b.num / g2)
        let (den, ov2) = (a.den / g2).multipliedReportingOverflow(by: b.den / g1)
        guard !ov1, !ov2 else { return nil }
        return Rational(num: num, den: den)
    }

    public static func div(_ a: Rational, _ b: Rational) -> Rational? {
        guard b.num != 0, let inv = Rational(num: b.den, den: b.num) else { return nil }
        return mul(a, inv)
    }

    public static func powInt(_ a: Rational, _ exp: Int64) -> Rational? {
        if exp == 0 { return Rational(num: 1, den: 1) }
        if exp < -62 || exp > 62 { return nil }
        var base = a
        var e = exp
        if e < 0 {
            guard base.num != 0, let inv = Rational(num: base.den, den: base.num) else { return nil }
            base = inv
            e = -e
        }
        var result = Rational(num: 1, den: 1)!
        var cur = base
        while e > 0 {
            if (e & 1) == 1 {
                guard let next = mul(result, cur) else { return nil }
                result = next
            }
            e >>= 1
            if e > 0 {
                guard let sq = mul(cur, cur) else { return nil }
                cur = sq
            }
        }
        return result
    }

    private static func gcd(_ a: Int64, _ b: Int64) -> Int64 {
        var x = a == Int64.min ? Int64.max : abs(a)
        var y = b == Int64.min ? Int64.max : abs(b)
        while y != 0 {
            let r = x % y
            x = y
            y = r
        }
        return max(1, x)
    }
}

public struct EvalValue: Equatable, Sendable {
    public let doubleValue: Double
    public let rational: Rational?
    public let isApproximate: Bool

    public init(doubleValue: Double, rational: Rational? = nil, isApproximate: Bool = false) {
        let normalized = (doubleValue == 0) ? 0.0 : doubleValue
        self.doubleValue = normalized
        self.rational = rational
        self.isApproximate = isApproximate
    }

    public var fractionString: String? {
        guard let r = rational, !r.isInteger else { return nil }
        return r.formatted
    }

    public var decimalString: String {
        if let r = rational, r.isInteger {
            return "\(r.num)"
        }
        return Self.formatDouble(doubleValue)
    }

    public static func formatDouble(_ v: Double) -> String {
        if v.isNaN { return "NaN" }
        if v.isInfinite { return v > 0 ? "∞" : "-∞" }
        let val = (abs(v) < 1e-15) ? 0.0 : v
        if val == 0 { return "0" }

        let mag = abs(val)
        if mag >= 1e12 || mag < 1e-6 {
            let s = String(format: "%.10e", val)
            return trimScientific(s)
        }

        // Check if very close to an integer
        let rounded = val.rounded()
        if abs(val - rounded) < 1e-12 && mag < 1e12 {
            return String(format: "%.0f", rounded == 0 ? 0 : rounded)
        }

        var s = String(format: "%.12g", val)
        if s.contains("e") || s.contains("E") {
            s = trimScientific(s)
        }
        return s
    }

    private static func trimScientific(_ s: String) -> String {
        let parts = s.lowercased().split(separator: "e")
        guard parts.count == 2 else { return s }
        var mantissa = String(parts[0])
        if mantissa.contains(".") {
            while mantissa.last == "0" { mantissa.removeLast() }
            if mantissa.last == "." { mantissa.removeLast() }
        }
        let expInt = Int(parts[1]) ?? 0
        return "\(mantissa)e\(expInt)"
    }
}

public enum EvalResult: Equatable, Sendable {
    case empty
    case incomplete
    case value(EvalValue)
    case error(String)
}

public struct ExpressionEngine: Sendable {
    public init() {}

    public func evaluate(_ raw: String, angleMode: AngleMode = .radians, ans: EvalValue? = nil) -> EvalResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }

        let tokens: [Token]
        do {
            tokens = try Tokenizer.tokenize(trimmed)
        } catch ParseError.incomplete {
            return .incomplete
        } catch let ParseError.syntax(msg) {
            return .error(msg)
        } catch {
            return .error(error.localizedDescription)
        }

        if tokens.isEmpty { return .empty }

        var parser = Parser(tokens: tokens, angleMode: angleMode, ans: ans)
        do {
            let val = try parser.parseExpression()
            if parser.peek != nil {
                return .error("Лишние символы в выражении")
            }
            if val.doubleValue.isNaN || val.doubleValue.isInfinite {
                return .error("Неопределённый результат")
            }
            return .value(val)
        } catch ParseError.incomplete {
            return .incomplete
        } catch let ParseError.syntax(msg) {
            return .error(msg)
        } catch let ParseError.math(msg) {
            return .error(msg)
        } catch {
            return .error(error.localizedDescription)
        }
    }
}

// MARK: - Tokenizer

private enum Token: Equatable {
    case number(String)
    case ident(String)
    case plus
    case minus
    case mul
    case div
    case pow
    case percent
    case bang
    case lparen
    case rparen
    case comma
}

private enum ParseError: Error {
    case incomplete
    case syntax(String)
    case math(String)
}

private enum Tokenizer {
    static func tokenize(_ input: String) throws -> [Token] {
        var out: [Token] = []
        let chars = Array(input)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace {
                i += 1
                continue
            }

            // Number literal (including scientific notation like 1.5e-3 or 2E4)
            if c.isNumber || (c == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                var num = ""
                var seenDot = false
                while i < chars.count && (chars[i].isNumber || (!seenDot && chars[i] == ".")) {
                    if chars[i] == "." { seenDot = true }
                    num.append(chars[i])
                    i += 1
                }
                // Scientific notation e/E followed by optional +/- and digits
                if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
                    let save = i
                    var expStr = String(chars[i])
                    i += 1
                    if i < chars.count && (chars[i] == "+" || chars[i] == "-" || chars[i] == "−") {
                        expStr.append(chars[i] == "−" ? "-" : chars[i])
                        i += 1
                    }
                    var expDigits = ""
                    while i < chars.count && chars[i].isNumber {
                        expDigits.append(chars[i])
                        i += 1
                    }
                    if !expDigits.isEmpty {
                        num += expStr + expDigits
                    } else if i == chars.count {
                        // Incomplete scientific notation like "2e" or "2e-"
                        throw ParseError.incomplete
                    } else {
                        // Could be implicit multiplication like "2e" where e is Euler's number!
                        i = save
                    }
                }
                out.append(.number(num))
                continue
            }

            // Identifiers & unicode math constants/functions
            if c == "π" {
                out.append(.ident("pi"))
                i += 1
                continue
            }
            if c == "√" {
                out.append(.ident("sqrt"))
                i += 1
                continue
            }
            if c == "∛" {
                out.append(.ident("cbrt"))
                i += 1
                continue
            }
            if c.isLetter || c == "_" {
                var id = ""
                while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") {
                    id.append(chars[i])
                    i += 1
                }
                out.append(.ident(id))
                continue
            }

            switch c {
            case "+": out.append(.plus)
            case "-", "−": out.append(.minus)
            case "*", "×", "·": out.append(.mul)
            case "/", "÷": out.append(.div)
            case "^": out.append(.pow)
            case "%": out.append(.percent)
            case "!": out.append(.bang)
            case "(": out.append(.lparen)
            case ")": out.append(.rparen)
            case ",": out.append(.comma)
            case ".": throw ParseError.incomplete
            default:
                throw ParseError.syntax("Неизвестный символ «\(c)»")
            }
            i += 1
        }
        return out
    }
}

// MARK: - Recursive Descent Parser

private struct Parser {
    let tokens: [Token]
    let angleMode: AngleMode
    let ans: EvalValue?
    var pos: Int = 0

    var peek: Token? {
        pos < tokens.count ? tokens[pos] : nil
    }

    mutating func consume() -> Token? {
        guard pos < tokens.count else { return nil }
        defer { pos += 1 }
        return tokens[pos]
    }

    mutating func parseExpression() throws -> EvalValue {
        try parseAdditive()
    }

    private mutating func parseAdditive() throws -> EvalValue {
        var left = try parseMultiplicative()
        while let tok = peek, tok == .plus || tok == .minus {
            _ = consume()
            let right = try parseMultiplicative()
            if tok == .plus {
                left = combineAdd(left, right)
            } else {
                left = combineSub(left, right)
            }
        }
        return left
    }

    private mutating func parseMultiplicative() throws -> EvalValue {
        var left = try parseUnary()
        while let tok = peek {
            if tok == .mul || tok == .div {
                _ = consume()
                let right = try parseUnary()
                if tok == .mul {
                    left = combineMul(left, right)
                } else {
                    left = try combineDiv(left, right)
                }
            } else if canStartImplicitMultiplication(tok) {
                let right = try parseUnary()
                left = combineMul(left, right)
            } else {
                break
            }
        }
        return left
    }

    private func canStartImplicitMultiplication(_ tok: Token) -> Bool {
        switch tok {
        case .lparen, .ident:
            return true
        default:
            return false
        }
    }

    // Standard math precedence: -2^2 = -(2^2) = -4
    private mutating func parseUnary() throws -> EvalValue {
        if let tok = peek, tok == .plus || tok == .minus {
            _ = consume()
            let val = try parseUnary()
            if tok == .minus {
                return negate(val)
            }
            return val
        }
        return try parsePower()
    }

    // Right-associative: 2^3^2 = 2^(3^2) = 512; allows unary minus on exponent: 2^-3 = 1/8
    private mutating func parsePower() throws -> EvalValue {
        var base = try parsePostfix()
        if peek == .pow {
            _ = consume()
            let exponent = try parseUnary()
            base = try combinePow(base, exponent)
        }
        return base
    }

    private mutating func parsePostfix() throws -> EvalValue {
        var val = try parsePrimary()
        while let tok = peek {
            if tok == .bang {
                _ = consume()
                val = try evalFactorial(val)
            } else if tok == .percent {
                _ = consume()
                let hundred = EvalValue(doubleValue: 100, rational: Rational(num: 100, den: 1))
                val = try combineDiv(val, hundred)
            } else {
                break
            }
        }
        return val
    }

    private mutating func parsePrimary() throws -> EvalValue {
        guard let tok = consume() else {
            throw ParseError.incomplete
        }

        switch tok {
        case .number(let str):
            guard let d = Double(str) else {
                throw ParseError.syntax("Некорректное число «\(str)»")
            }
            let r = Rational.fromDecimalString(str)
            return EvalValue(doubleValue: d, rational: r, isApproximate: false)

        case .lparen:
            if peek == nil { throw ParseError.incomplete }
            let val = try parseExpression()
            guard let next = peek else {
                throw ParseError.incomplete
            }
            guard next == .rparen else {
                throw ParseError.syntax("Ожидалась «)»")
            }
            _ = consume()
            return val

        case .ident(let rawName):
            let name = rawName.lowercased()
            // Function call with parentheses or prefix sqrt/cbrt
            if peek == .lparen {
                _ = consume()
                var args: [EvalValue] = []
                if peek == nil { throw ParseError.incomplete }
                if peek != .rparen {
                    while true {
                        args.append(try parseExpression())
                        if peek == .comma {
                            _ = consume()
                            if peek == nil { throw ParseError.incomplete }
                            continue
                        }
                        break
                    }
                }
                guard let closing = peek else {
                    throw ParseError.incomplete
                }
                guard closing == .rparen else {
                    throw ParseError.syntax("Ожидалась «)» после аргументов \(rawName)")
                }
                _ = consume()
                return try evalFunction(name: name, args: args)
            }

            // Prefix √9 or ∛27 without parentheses
            if name == "sqrt" || name == "cbrt" {
                let arg = try parseUnary()
                return try evalFunction(name: name, args: [arg])
            }

            switch name {
            case "pi":
                return EvalValue(doubleValue: .pi, rational: nil, isApproximate: true)
            case "e":
                return EvalValue(doubleValue: M_E, rational: nil, isApproximate: true)
            case "ans":
                return ans ?? EvalValue(doubleValue: 0, rational: Rational(num: 0, den: 1))
            default:
                // Might be mid-typing a function name like "si" or "sin" before "("
                if Self.knownFunctions.contains(where: { $0.hasPrefix(name) }) && peek == nil {
                    throw ParseError.incomplete
                }
                throw ParseError.syntax("Неизвестная функция «\(rawName)»")
            }

        default:
            throw ParseError.syntax("Неожиданный токен")
        }
    }

    private static let knownFunctions: Set<String> = [
        "sin", "cos", "tan", "asin", "acos", "atan",
        "sinh", "cosh", "tanh", "asinh", "acosh", "atanh",
        "ln", "log", "log10", "log2", "exp",
        "sqrt", "cbrt", "abs", "floor", "ceil", "round",
        "ncr", "comb", "npr", "perm", "fact"
    ]

    // MARK: - Arithmetic Helpers

    private func negate(_ v: EvalValue) -> EvalValue {
        if let r = v.rational, r.num != Int64.min, let neg = Rational(num: -r.num, den: r.den) {
            return EvalValue(doubleValue: -v.doubleValue, rational: neg, isApproximate: v.isApproximate)
        }
        return EvalValue(doubleValue: -v.doubleValue, rational: nil, isApproximate: true)
    }

    private func combineAdd(_ a: EvalValue, _ b: EvalValue) -> EvalValue {
        if let ra = a.rational, let rb = b.rational, let sum = Rational.add(ra, rb) {
            return EvalValue(doubleValue: sum.doubleValue, rational: sum, isApproximate: a.isApproximate || b.isApproximate)
        }
        return EvalValue(doubleValue: a.doubleValue + b.doubleValue, rational: nil, isApproximate: true)
    }

    private func combineSub(_ a: EvalValue, _ b: EvalValue) -> EvalValue {
        if let ra = a.rational, let rb = b.rational, let diff = Rational.sub(ra, rb) {
            return EvalValue(doubleValue: diff.doubleValue, rational: diff, isApproximate: a.isApproximate || b.isApproximate)
        }
        return EvalValue(doubleValue: a.doubleValue - b.doubleValue, rational: nil, isApproximate: true)
    }

    private func combineMul(_ a: EvalValue, _ b: EvalValue) -> EvalValue {
        if let ra = a.rational, let rb = b.rational, let prod = Rational.mul(ra, rb) {
            return EvalValue(doubleValue: prod.doubleValue, rational: prod, isApproximate: a.isApproximate || b.isApproximate)
        }
        return EvalValue(doubleValue: a.doubleValue * b.doubleValue, rational: nil, isApproximate: true)
    }

    private func combineDiv(_ a: EvalValue, _ b: EvalValue) throws -> EvalValue {
        if b.doubleValue == 0 {
            throw ParseError.math("Деление на ноль")
        }
        if let ra = a.rational, let rb = b.rational, let quot = Rational.div(ra, rb) {
            return EvalValue(doubleValue: quot.doubleValue, rational: quot, isApproximate: a.isApproximate || b.isApproximate)
        }
        return EvalValue(doubleValue: a.doubleValue / b.doubleValue, rational: nil, isApproximate: true)
    }

    private func combinePow(_ a: EvalValue, _ b: EvalValue) throws -> EvalValue {
        if a.doubleValue < 0 && b.doubleValue.rounded() != b.doubleValue {
            throw ParseError.math("Степень отрицательного числа не определена в ℝ")
        }
        if a.doubleValue == 0 && b.doubleValue < 0 {
            throw ParseError.math("Деление на ноль")
        }
        if let ra = a.rational, let rb = b.rational, rb.isInteger, let res = Rational.powInt(ra, rb.num) {
            return EvalValue(doubleValue: res.doubleValue, rational: res, isApproximate: a.isApproximate || b.isApproximate)
        }
        let d = pow(a.doubleValue, b.doubleValue)
        if d.isNaN || d.isInfinite {
            throw ParseError.math("Переполнение степени")
        }
        return EvalValue(doubleValue: d, rational: nil, isApproximate: true)
    }

    private func evalFactorial(_ v: EvalValue) throws -> EvalValue {
        if v.doubleValue < 0 {
            throw ParseError.math("Факториал отрицательного числа")
        }
        if let r = v.rational, r.isInteger {
            let n = r.num
            if n <= 20 {
                var acc: Int64 = 1
                if n > 1 {
                    for k in 2...n { acc *= k }
                }
                return EvalValue(doubleValue: Double(acc), rational: Rational(num: acc, den: 1), isApproximate: false)
            }
        }
        let g = tgamma(v.doubleValue + 1.0)
        if g.isNaN || g.isInfinite {
            throw ParseError.math("Переполнение факториала")
        }
        return EvalValue(doubleValue: g, rational: nil, isApproximate: true)
    }

    private func evalFunction(name: String, args: [EvalValue]) throws -> EvalValue {
        func requireCount(_ expected: Int) throws {
            guard args.count == expected else {
                throw ParseError.syntax("\(name) требует \(expected) арг.")
            }
        }

        let toRad: (Double) -> Double = { angleMode == .degrees ? $0 * .pi / 180.0 : $0 }
        let fromRad: (Double) -> Double = { angleMode == .degrees ? $0 * 180.0 / .pi : $0 }

        switch name {
        case "sin":
            try requireCount(1)
            return EvalValue(doubleValue: sin(toRad(args[0].doubleValue)), isApproximate: true)
        case "cos":
            try requireCount(1)
            return EvalValue(doubleValue: cos(toRad(args[0].doubleValue)), isApproximate: true)
        case "tan":
            try requireCount(1)
            let rad = toRad(args[0].doubleValue)
            if abs(cos(rad)) < 1e-15 { throw ParseError.math("tan не определён") }
            return EvalValue(doubleValue: tan(rad), isApproximate: true)
        case "asin":
            try requireCount(1)
            guard abs(args[0].doubleValue) <= 1 else { throw ParseError.math("asin вне [-1, 1]") }
            return EvalValue(doubleValue: fromRad(asin(args[0].doubleValue)), isApproximate: true)
        case "acos":
            try requireCount(1)
            guard abs(args[0].doubleValue) <= 1 else { throw ParseError.math("acos вне [-1, 1]") }
            return EvalValue(doubleValue: fromRad(acos(args[0].doubleValue)), isApproximate: true)
        case "atan":
            try requireCount(1)
            return EvalValue(doubleValue: fromRad(atan(args[0].doubleValue)), isApproximate: true)
        case "sinh":
            try requireCount(1)
            return EvalValue(doubleValue: sinh(args[0].doubleValue), isApproximate: true)
        case "cosh":
            try requireCount(1)
            return EvalValue(doubleValue: cosh(args[0].doubleValue), isApproximate: true)
        case "tanh":
            try requireCount(1)
            return EvalValue(doubleValue: tanh(args[0].doubleValue), isApproximate: true)
        case "asinh":
            try requireCount(1)
            return EvalValue(doubleValue: asinh(args[0].doubleValue), isApproximate: true)
        case "acosh":
            try requireCount(1)
            guard args[0].doubleValue >= 1 else { throw ParseError.math("acosh требует x ≥ 1") }
            return EvalValue(doubleValue: acosh(args[0].doubleValue), isApproximate: true)
        case "atanh":
            try requireCount(1)
            guard abs(args[0].doubleValue) < 1 else { throw ParseError.math("atanh вне (-1, 1)") }
            return EvalValue(doubleValue: atanh(args[0].doubleValue), isApproximate: true)
        case "ln":
            try requireCount(1)
            guard args[0].doubleValue > 0 else { throw ParseError.math("ln требует x > 0") }
            return EvalValue(doubleValue: log(args[0].doubleValue), isApproximate: true)
        case "log", "log10":
            try requireCount(1)
            guard args[0].doubleValue > 0 else { throw ParseError.math("log10 требует x > 0") }
            return EvalValue(doubleValue: log10(args[0].doubleValue), isApproximate: true)
        case "log2":
            try requireCount(1)
            guard args[0].doubleValue > 0 else { throw ParseError.math("log2 требует x > 0") }
            return EvalValue(doubleValue: log2(args[0].doubleValue), isApproximate: true)
        case "exp":
            try requireCount(1)
            return EvalValue(doubleValue: exp(args[0].doubleValue), isApproximate: true)
        case "sqrt":
            try requireCount(1)
            guard args[0].doubleValue >= 0 else { throw ParseError.math("Корень из отрицательного числа") }
            let d = sqrt(args[0].doubleValue)
            if let r = args[0].rational, r.isInteger, r.num >= 0 {
                if let s = Int64(exactly: d.rounded()), s >= 0 {
                    let (sq, ov) = s.multipliedReportingOverflow(by: s)
                    if !ov && sq == r.num {
                        return EvalValue(doubleValue: Double(s), rational: Rational(num: s, den: 1), isApproximate: false)
                    }
                }
            }
            return EvalValue(doubleValue: d, isApproximate: true)
        case "cbrt":
            try requireCount(1)
            return EvalValue(doubleValue: cbrt(args[0].doubleValue), isApproximate: true)
        case "abs":
            try requireCount(1)
            if let r = args[0].rational, r.num != Int64.min, let ar = Rational(num: abs(r.num), den: r.den) {
                return EvalValue(doubleValue: abs(args[0].doubleValue), rational: ar, isApproximate: args[0].isApproximate)
            }
            return EvalValue(doubleValue: abs(args[0].doubleValue), isApproximate: args[0].isApproximate)
        case "floor":
            try requireCount(1)
            let f = floor(args[0].doubleValue)
            let r = (abs(f) < 9e18) ? Rational(num: Int64(f), den: 1) : nil
            return EvalValue(doubleValue: f, rational: r, isApproximate: false)
        case "ceil":
            try requireCount(1)
            let c = ceil(args[0].doubleValue)
            let r = (abs(c) < 9e18) ? Rational(num: Int64(c), den: 1) : nil
            return EvalValue(doubleValue: c, rational: r, isApproximate: false)
        case "round":
            try requireCount(1)
            let rnd = args[0].doubleValue.rounded()
            let r = (abs(rnd) < 9e18) ? Rational(num: Int64(rnd), den: 1) : nil
            return EvalValue(doubleValue: rnd, rational: r, isApproximate: false)
        case "fact":
            try requireCount(1)
            return try evalFactorial(args[0])
        case "ncr", "comb":
            try requireCount(2)
            return try evalCombinatorics(nVal: args[0], rVal: args[1], ordered: false)
        case "npr", "perm":
            try requireCount(2)
            return try evalCombinatorics(nVal: args[0], rVal: args[1], ordered: true)
        default:
            throw ParseError.syntax("Неизвестная функция «\(name)»")
        }
    }

    private func evalCombinatorics(nVal: EvalValue, rVal: EvalValue, ordered: Bool) throws -> EvalValue {
        let nf = nVal.doubleValue
        let rf = rVal.doubleValue
        guard nf.isFinite, rf.isFinite, nf >= 0, rf >= 0, nf.rounded() == nf, rf.rounded() == rf else {
            throw ParseError.math("n и r должны быть целыми ≥ 0")
        }
        guard rf <= nf else {
            return EvalValue(doubleValue: 0, rational: Rational(num: 0, den: 1), isApproximate: false)
        }
        guard let n = Int64(exactly: nf), let r = Int64(exactly: rf), n <= 1_000_000 else {
            // Prevent catastrophic Double precision loss where (nf + 1) == nf makes lgamma difference collapse to 0 -> 1.0
            throw ParseError.math("Слишком большое n для комбинаторики")
        }
        if ordered {
            var acc: Int64 = 1
            var overflow = false
            if r > 0 {
                for i in 0..<r {
                    let (next, ov) = acc.multipliedReportingOverflow(by: n - i)
                    if ov { overflow = true; break }
                    acc = next
                }
            }
            if !overflow {
                return EvalValue(doubleValue: Double(acc), rational: Rational(num: acc, den: 1), isApproximate: false)
            }
            let approx = exp(lgamma(Double(n + 1)) - lgamma(Double(n - r + 1)))
            return EvalValue(doubleValue: approx, rational: nil, isApproximate: true)
        } else {
            let k = min(r, n - r)
            var acc: Int64 = 1
            var overflow = false
            if k > 0 {
                for i in 1...k {
                    let (mul, ov) = acc.multipliedReportingOverflow(by: n - k + i)
                    if ov { overflow = true; break }
                    acc = mul / i
                }
            }
            if !overflow {
                return EvalValue(doubleValue: Double(acc), rational: Rational(num: acc, den: 1), isApproximate: false)
            }
            let approx = exp(lgamma(Double(n + 1)) - lgamma(Double(k + 1)) - lgamma(Double(n - k + 1)))
            return EvalValue(doubleValue: approx, rational: nil, isApproximate: true)
        }
    }
}
