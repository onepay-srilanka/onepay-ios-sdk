import Foundation

/// Supported card networks.
public enum CardBrand: String, Sendable, CaseIterable {
    case visa, mastercard, amex, diners, discover

    public var label: String {
        switch self {
        case .visa: return "VISA"
        case .mastercard: return "Mastercard"
        case .amex: return "AMEX"
        case .diners: return "Diners Club"
        case .discover: return "Discover"
        }
    }

    /// Detects the brand from the digits typed so far, or nil when unknown.
    public static func detect(_ input: String) -> CardBrand? {
        let n = Array(digitsOnly(input))
        guard let first = n.first else { return nil }
        let second = n.count > 1 ? n[1] : nil
        if first == "4" { return .visa }
        if let second {
            if first == "5", ("1"..."5").contains(second) { return .mastercard }
            if first == "2", ("2"..."7").contains(second) { return .mastercard }
            if first == "3", second == "4" || second == "7" { return .amex }
            if first == "3", second == "0" || second == "6" || second == "8" { return .diners }
        }
        if first == "6" { return .discover }
        return nil
    }
}

public func digitsOnly(_ v: String) -> String { String(v.filter { $0.isASCII && $0.isNumber }) }

/// Luhn checksum.
public func passesLuhn(_ number: String) -> Bool {
    let d = digitsOnly(number)
    guard d.count >= 12 else { return false }
    var sum = 0
    var alt = false
    for c in d.reversed() {
        var n = Int(c.asciiValue! - 48)
        if alt {
            n *= 2
            if n > 9 { n -= 9 }
        }
        sum += n
        alt.toggle()
    }
    return sum % 10 == 0
}

/// Whether `MM / YY` is a real month that has not expired yet.
public func isExpiryValid(_ expiry: String, now: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> Bool {
    let d = digitsOnly(expiry)
    guard d.count == 4, let month = Int(d.prefix(2)), let yy = Int(d.suffix(2)) else { return false }
    let year = 2000 + yy
    guard (1...12).contains(month) else { return false }
    let today = calendar.dateComponents([.year, .month], from: now)
    return year > today.year! || (year == today.year! && month >= today.month!)
}

/// Formats a card number as groups of four (up to 19 digits).
public func formatCardNumber(_ v: String) -> String {
    let d = Array(digitsOnly(v).prefix(19))
    var out = ""
    for (i, c) in d.enumerated() {
        if i > 0, i % 4 == 0 { out.append(" ") }
        out.append(c)
    }
    return out
}

/// Formats expiry as `MM / YY`.
public func formatExpiry(_ v: String) -> String {
    let d = String(digitsOnly(v).prefix(4))
    return d.count > 2 ? "\(d.prefix(2)) / \(d.dropFirst(2))" : d
}

/// Formats a Sri Lankan national mobile number as `7X XXX XXXX`.
public func formatPhone(_ v: String) -> String {
    var d = digitsOnly(v)
    // A pasted or autofilled +94 number; no mobile number starts with 94.
    if d.count >= 11, d.hasPrefix("94") { d = String(d.dropFirst(2)) }
    if d.hasPrefix("0") { d = String(d.dropFirst()) }
    let c = Array(d.prefix(9))
    var parts: [String] = []
    if !c.isEmpty { parts.append(String(c[0..<min(2, c.count)])) }
    if c.count > 2 { parts.append(String(c[2..<min(5, c.count)])) }
    if c.count > 5 { parts.append(String(c[5...])) }
    return parts.joined(separator: " ")
}

/// Formats minor units as a grouped number, e.g. `2,020.00` (no currency).
public func formatAmount(_ amountMinor: Int) -> String {
    let negative = amountMinor < 0
    let abs = Swift.abs(amountMinor)
    let whole = Array(String(abs / 100))
    var grouped = ""
    for (i, c) in whole.enumerated() {
        if i > 0, (whole.count - i) % 3 == 0 { grouped.append(",") }
        grouped.append(c)
    }
    return "\(negative ? "-" : "")\(grouped).\(String(format: "%02d", abs % 100))"
}

/// Formats minor units as `LKR 2,020.00`.
public func formatMoney(_ amountMinor: Int, currency: String) -> String {
    "\(currency) \(formatAmount(amountMinor))"
}
