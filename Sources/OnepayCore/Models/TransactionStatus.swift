import Foundation

/// Where a transaction stands, as far as Onepay's backend knows.
public enum TransactionState: String, Sendable {
    /// Money was taken.
    case paid
    /// Not final yet (or not a state this SDK knows): keep asking.
    case pending
    /// The payment failed or timed out. Final.
    case failed
}

/// Parsed `v3/transaction/status/` response.
///
/// The endpoint's boolean `status` is false for both pending and failed
/// payments, so the free-text `transaction_status` decides between them.
public struct TransactionStatus: Sendable, Equatable {
    public let state: TransactionState
    public let ipgTransactionId: String
    public let amount: Double?
    public let currency: String?
    public let paidOn: Date?
    /// `transaction_status` as sent.
    public let rawStatus: String?

    public init(state: TransactionState, ipgTransactionId: String, amount: Double? = nil,
                currency: String? = nil, paidOn: Date? = nil, rawStatus: String? = nil) {
        self.state = state
        self.ipgTransactionId = ipgTransactionId
        self.amount = amount
        self.currency = currency
        self.paidOn = paidOn
        self.rawStatus = rawStatus
    }

    /// Reads the body of a 200 response.
    public static func fromResponse(_ json: JSON) throws -> TransactionStatus {
        guard let data = json["data"], data.isObject else {
            throw OnepayAPIError(.invalid, "Transaction status response had no data.")
        }
        let text = data["transaction_status"]?.stringValue
        let amount: Double?
        switch data["amount"] {
        case let .int(i)?: amount = Double(i)
        case let .double(d)?: amount = d
        default: amount = nil
        }
        return TransactionStatus(
            state: classify(paid: data["status"]?.boolValue == true, transactionStatus: text),
            ipgTransactionId: data["ipg_transaction_id"]?.stringValue ?? "",
            amount: amount,
            currency: data["currency"]?.stringValue,
            paidOn: parseTime(data["paid_on"]?.stringValue),
            rawStatus: text
        )
    }

    /// `transaction_status` is free text ("PENDING", "CARD FAILED", ...), so
    /// the keywords are matched anywhere in it, ignoring case. Anything
    /// unrecognised stays pending: the poll then ends as "unconfirmed" rather
    /// than guessing.
    public static func classify(paid: Bool, transactionStatus: String?) -> TransactionState {
        if paid { return .paid }
        let s = (transactionStatus ?? "").uppercased()
        if s.contains("FAILED") || s.contains("TIMED_OUT") { return .failed }
        return .pending
    }

    /// The outcome of a payment with `wallet`, or nil while it is pending.
    ///
    /// Only a failure the wallet wrote itself (`statusPrefix`, e.g.
    /// `FRIMI_FAILED`) counts: the column is shared by every payment method,
    /// so an earlier card failure must not end this payment.
    public func toWalletOutcome(request: PaymentRequest, paidWith: String, wallet: WalletProvider,
                                statusPrefix: String, now: Date = Date()) -> PaymentOutcome? {
        guard state == .failed else { return toOutcome(request: request, paidWith: paidWith, now: now) }
        let s = (rawStatus ?? "").uppercased()
        guard s.hasPrefix(statusPrefix) else { return nil }
        return .declined(s.contains("TIMED_OUT") ? WalletMessages.timedOut(wallet) : WalletMessages.failed(wallet))
    }

    /// `paid_on` is nil until paid; the format is "2021-10-05 11:16:42".
    static func parseTime(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        // Dart's DateTime.tryParse reads a time without an offset as local time.
        f.timeZone = .current
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss.SSSSSS", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: value) { return d }
        }
        return ISO8601DateFormatter().date(from: value)
    }

    /// The receipt for a paid transaction. The amount and currency are the
    /// server's; the order id is the merchant's own.
    public func toReceipt(request: PaymentRequest, paidWith: String, now: Date = Date()) -> PaymentReceipt {
        PaymentReceipt(
            reference: ipgTransactionId,
            paidAt: paidOn ?? now,
            paidWith: paidWith,
            orderId: request.orderId,
            amountMinor: amount.map { Int(($0 * 100).rounded()) } ?? request.amountMinor,
            currency: currency ?? request.currency
        )
    }

    /// The outcome to show, or nil while the payment is still pending.
    public func toOutcome(request: PaymentRequest, paidWith: String, now: Date = Date()) -> PaymentOutcome? {
        switch state {
        case .paid: return .paid(toReceipt(request: request, paidWith: paidWith, now: now))
        case .failed:
            return .declined(Declined(
                title: "Payment was not completed",
                message: "The payment did not go through. No money was taken, or it will be "
                    + "returned to you automatically. You can try again.",
                code: "failed"
            ))
        case .pending: return nil
        }
    }
}
