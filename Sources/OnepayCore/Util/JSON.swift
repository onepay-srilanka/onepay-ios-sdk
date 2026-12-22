import Foundation

/// A JSON value that keeps object key order and tells booleans from numbers,
/// which `JSONSerialization` alone does not.
///
/// The Onepay API sends some numbers as text and some booleans as numbers, so
/// responses are read leniently through the accessors below rather than with
/// `Codable`.
public enum JSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSON])
    /// Keys in the order they were written or read.
    case object([(String, JSON)])
    /// A number written exactly as given, for amounts that must keep the
    /// format the backend signs (`100.0`, `2020.1`).
    case rawNumber(String)

    public static func == (lhs: JSON, rhs: JSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case let (.bool(a), .bool(b)): return a == b
        case let (.int(a), .int(b)): return a == b
        case let (.double(a), .double(b)): return a == b
        case let (.string(a), .string(b)): return a == b
        case let (.array(a), .array(b)): return a == b
        case let (.rawNumber(a), .rawNumber(b)): return a == b
        case let (.object(a), .object(b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    // MARK: Reading

    /// Parses `data`. Throws when it is not JSON.
    public static func parse(_ data: Data) throws -> JSON {
        let any = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        return JSON(any: any)
    }

    init(any: Any) {
        switch any {
        case is NSNull:
            self = .null
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else if CFNumberIsFloatType(n) {
                self = .double(n.doubleValue)
            } else {
                self = .int(n.intValue)
            }
        case let s as String:
            self = .string(s)
        case let a as [Any]:
            self = .array(a.map(JSON.init(any:)))
        case let d as [String: Any]:
            self = .object(d.keys.sorted().map { ($0, JSON(any: d[$0]!)) })
        default:
            self = .null
        }
    }

    public subscript(key: String) -> JSON? {
        guard case let .object(pairs) = self else { return nil }
        return pairs.first(where: { $0.0 == key })?.1
    }

    public var objectValue: [(String, JSON)]? {
        if case let .object(o) = self { return o }
        return nil
    }

    public var arrayValue: [JSON]? {
        if case let .array(a) = self { return a }
        return nil
    }

    public var stringValue: String? {
        if case let .string(s) = self { return s }
        return nil
    }

    /// Only a JSON integer (Dart's `is int`).
    public var intValue: Int? {
        if case let .int(i) = self { return i }
        return nil
    }

    public var boolValue: Bool? {
        if case let .bool(b) = self { return b }
        return nil
    }

    public var isObject: Bool { objectValue != nil }

    /// A number, or text holding one ("10", "1,000.50").
    var lenientNumber: Double? {
        switch self {
        case let .int(i): return Double(i)
        case let .double(d): return d.isFinite ? d : nil
        case let .string(s):
            return Double(s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    /// An integer, or text holding one (Dart's `int.tryParse('$v')`).
    var lenientInt: Int? {
        switch self {
        case let .int(i): return i
        case let .string(s): return Int(s)
        default: return nil
        }
    }

    /// Text as Dart prints it with `'$v'`, used where the API is loose about
    /// types.
    var interpolated: String {
        switch self {
        case .null: return "null"
        case let .bool(b): return b ? "true" : "false"
        case let .int(i): return String(i)
        case let .double(d): return JSON.dartDouble(d)
        case let .string(s): return s
        case let .rawNumber(r): return r
        case .array, .object: return encoded
        }
    }

    // MARK: Writing

    /// Compact JSON, keys in order.
    public var encoded: String {
        var out = ""
        write(into: &out)
        return out
    }

    public var data: Data { Data(encoded.utf8) }

    private func write(into out: inout String) {
        switch self {
        case .null: out += "null"
        case let .bool(b): out += b ? "true" : "false"
        case let .int(i): out += String(i)
        case let .double(d): out += JSON.dartDouble(d)
        case let .rawNumber(r): out += r
        case let .string(s): JSON.writeString(s, into: &out)
        case let .array(a):
            out += "["
            for (i, v) in a.enumerated() {
                if i > 0 { out += "," }
                v.write(into: &out)
            }
            out += "]"
        case let .object(o):
            out += "{"
            for (i, (k, v)) in o.enumerated() {
                if i > 0 { out += "," }
                JSON.writeString(k, into: &out)
                out += ":"
                v.write(into: &out)
            }
            out += "}"
        }
    }

    private static func writeString(_ s: String, into out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20:
                out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }

    /// A double the way Dart's `jsonEncode` writes it: always with a decimal
    /// part (`100.0`).
    static func dartDouble(_ d: Double) -> String {
        if d.isFinite, d == d.rounded(), abs(d) < 1e15 {
            return String(format: "%.1f", d)
        }
        return "\(d)"
    }

    /// An amount in minor units as the decimal number the checkout API signs:
    /// what Dart writes for `amountMinor / 100` (`10000` → `100.0`,
    /// `202010` → `2020.1`, `202015` → `2020.15`).
    public static func amount(minor: Int) -> JSON {
        let sign = minor < 0 ? "-" : ""
        let abs = Swift.abs(minor)
        let whole = abs / 100
        let cents = abs % 100
        let fraction: String
        if cents == 0 {
            fraction = "0"
        } else if cents % 10 == 0 {
            fraction = String(cents / 10)
        } else {
            fraction = String(format: "%02d", cents)
        }
        return .rawNumber("\(sign)\(whole).\(fraction)")
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) { self = .object(elements) }
    public init(nilLiteral: ()) { self = .null }
}
