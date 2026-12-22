import Foundation

/// Whether the typed card belongs to a discount.
public enum DiscountCardMatch: Sendable {
    /// Too few digits to tell, or the discount lists no card ranges.
    case unchecked
    case matches
    /// The card is outside the discount; it cannot be paid at the lower price.
    case mismatch
}

/// One bank offer this payment is eligible for.
public struct CardDiscount: Sendable, Equatable, Identifiable {
    public let discountId: String
    public let bankId: Int
    public let bankName: String
    /// https address of the bank's logo, or nil (initials are shown instead).
    public let bankLogo: URL?
    public let percentage: Double
    public let amountBeforeMinor: Int
    public let amountAfterMinor: Int
    /// Leading digits of the cards in the offer (6 or 8 digits).
    public let bins: [String]
    /// `CREDIT` or `DEBIT`.
    public let cardType: String
    /// `VISA`, `MASTERCARD` or `AMEX`.
    public let paymentMethod: String

    public var id: String { discountId }

    public init(
        discountId: String, bankName: String, percentage: Double, amountBeforeMinor: Int, amountAfterMinor: Int,
        bankId: Int = 0, bankLogo: URL? = nil, bins: [String] = [], cardType: String = "", paymentMethod: String = ""
    ) {
        self.discountId = discountId
        self.bankId = bankId
        self.bankName = bankName
        self.bankLogo = bankLogo
        self.percentage = percentage
        self.amountBeforeMinor = amountBeforeMinor
        self.amountAfterMinor = amountAfterMinor
        self.bins = bins
        self.cardType = cardType
        self.paymentMethod = paymentMethod
    }

    /// "10" or "12.5".
    public var percentLabel: String { formatPercent(percentage) }

    /// "Visa credit card".
    public var cardLabel: String {
        let method = paymentMethod.trimmingCharacters(in: .whitespaces)
        let network: String
        switch method.uppercased() {
        case "VISA": network = "Visa"
        case "MASTERCARD": network = "Mastercard"
        case "AMEX": network = "Amex"
        default: network = method
        }
        let type = cardType.trimmingCharacters(in: .whitespaces)
        let words = ([network, type.lowercased(), "card"].filter { !$0.isEmpty }).joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Two letters for the bank's mark when it has no logo.
    public var initials: String {
        let words = bankName.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    /// Reads the eligible discounts. Entries without an id or an amount are
    /// skipped. Throws when `data` is not a list.
    public static func list(fromResponse json: JSON) throws -> [CardDiscount] {
        guard let data = json["data"]?.arrayValue else {
            throw OnepayAPIError(.invalid, "Eligible discounts response had no data list.")
        }
        var discounts: [CardDiscount] = []
        for item in data where item.isObject {
            let id = text(item["discount_id"])
            guard !id.isEmpty,
                  let before = minor(item["amount_before_discount"]),
                  let after = minor(item["amount_after_discount"]),
                  let percentage = item["discount_percentage"]?.lenientNumber else { continue }
            let name = text(item["bank_name"])
            let logo = URL(string: text(item["bank_logo"]))
            discounts.append(CardDiscount(
                discountId: id,
                bankName: name.isEmpty ? text(item["bank_official_name"]) : name,
                percentage: percentage,
                amountBeforeMinor: before,
                amountAfterMinor: after,
                bankId: item["bank_id"]?.lenientNumber.map { Int($0) } ?? 0,
                bankLogo: logo?.scheme == "https" && !(logo?.host ?? "").isEmpty ? logo : nil,
                bins: parseBins(item["bins"]),
                cardType: text(item["card_type"]),
                paymentMethod: text(item["payment_method"])
            ))
        }
        return discounts
    }
}

/// The discount the backend applied to the transaction.
public struct AppliedDiscount: Sendable, Equatable {
    public let discountId: String
    /// What the customer pays now.
    public let totalPayableMinor: Int
    /// What the customer saves.
    public let discountMinor: Int
    public let percentage: Double?
    /// Leading digits of the cards that may pay at the lower price.
    public let bins: [String]

    public init(discountId: String, totalPayableMinor: Int, discountMinor: Int, percentage: Double? = nil, bins: [String] = []) {
        self.discountId = discountId
        self.totalPayableMinor = totalPayableMinor
        self.discountMinor = discountMinor
        self.percentage = percentage
        self.bins = bins
    }

    /// Reads the apply response. Throws when the new total is missing: the
    /// sheet never works it out by itself.
    public static func fromResponse(_ json: JSON) throws -> AppliedDiscount {
        guard let data = json["data"], data.isObject, let total = minor(data["total_payable_amount"]) else {
            throw OnepayAPIError(.invalid, "Apply discount response had no total_payable_amount.")
        }
        return AppliedDiscount(
            discountId: text(data["discount_id"]),
            totalPayableMinor: total,
            discountMinor: minor(data["discount_amount"]) ?? 0,
            percentage: data["discount_percentage"]?.lenientNumber,
            bins: parseBins(data["bank_bins"])
        )
    }
}

/// Reads the reset response: the total to pay, in minor units. Throws when it
/// is missing or the discount is still on.
public func totalFromResetResponse(_ json: JSON) throws -> Int {
    if let data = json["data"], data.isObject, data["is_discount"]?.boolValue != true,
       let total = minor(data["total_payable_amount"]) {
        return total
    }
    throw OnepayAPIError(.invalid, "Reset discount response did not confirm the full amount.")
}

/// Digits needed before a card is judged: the shortest range the backend uses.
private let minBinDigits = 6

/// Whether `cardNumber` is in one of `bins`.
public func matchDiscountCard(_ cardNumber: String, bins: [String]) -> DiscountCardMatch {
    let digits = digitsOnly(cardNumber)
    if bins.isEmpty || digits.count < minBinDigits { return .unchecked }
    if bins.contains(where: { digits.hasPrefix($0) }) { return .matches }
    // Six digits typed may still grow into an eight-digit range.
    if bins.contains(where: { $0.hasPrefix(digits) }) { return .unchecked }
    return .mismatch
}

/// "10" for 10 and 10.0, "12.5" for 12.5.
public func formatPercent(_ value: Double) -> String {
    value == value.rounded() ? String(Int(value.rounded())) : "\(value)"
}

private func minor(_ v: JSON?) -> Int? {
    guard let n = v?.lenientNumber, n >= 0 else { return nil }
    return Int((n * 100).rounded())
}

private func text(_ v: JSON?) -> String {
    switch v {
    case let .string(s)?: return s.trimmingCharacters(in: .whitespacesAndNewlines)
    case .int?, .double?: return v!.interpolated
    default: return ""
    }
}

private func parseBins(_ v: JSON?) -> [String] {
    (v?.arrayValue ?? []).map { digitsOnly(text($0)) }.filter { !$0.isEmpty }
}
