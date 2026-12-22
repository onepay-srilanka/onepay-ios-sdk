import Foundation

/// A checkout created on the Onepay backend.
public struct CheckoutTransaction: Sendable, Equatable, CustomStringConvertible {
    /// Identifies the payment on every later call.
    public let ipgTransactionId: String

    /// Short-lived secret for this transaction only (`ocs_…`), sent as a
    /// bearer token on the payment calls. Never logged.
    public let clientSecret: String

    /// The app identity hash the checkout was created for. The client secret
    /// only works together with it.
    public let identityHash: String

    /// How long the payment session lasts from the moment the checkout was
    /// created, in seconds. Nil when the backend did not say; the sheet then
    /// never ends the session itself.
    public let sessionLifetime: TimeInterval?

    public init(
        ipgTransactionId: String,
        clientSecret: String = "",
        identityHash: String = "",
        sessionLifetime: TimeInterval? = nil
    ) {
        self.ipgTransactionId = ipgTransactionId
        self.clientSecret = clientSecret
        self.identityHash = identityHash
        self.sessionLifetime = sessionLifetime
    }

    public var description: String {
        "CheckoutTransaction(ipgTransactionId: \(ipgTransactionId), clientSecret: <redacted>, "
            + "identityHash: <redacted>, sessionLifetime: \(sessionLifetime.map { "\($0)s" } ?? "nil"))"
    }
}

/// One entry of the verify response's `provider_keys`.
public struct ProviderKey: Sendable, Equatable {
    public let id: Int
    /// Provider name as the backend sends it, e.g. `MASTERCARD`, `Q-PLUS`.
    public let key: String
    public let merchantIdentifier: String?

    public init(id: Int, key: String, merchantIdentifier: String? = nil) {
        self.id = id
        self.key = key
        self.merchantIdentifier = merchantIdentifier
    }

    /// ``key`` upper-cased and trimmed, for matching.
    public var normalized: String { key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
}

/// What the gateway offers for one checkout (response of the verify call).
public struct PaymentOptions: Sendable, Equatable {
    /// Providers the backend enabled for this merchant.
    public let providerKeys: [ProviderKey]
    /// `transaction_status` of the checkout.
    public let transactionStatus: String?
    /// `is_eligible_for_discount`: the customer may pay with a bank card discount.
    public let eligibleForDiscount: Bool

    public init(providerKeys: [ProviderKey], transactionStatus: String? = nil, eligibleForDiscount: Bool = false) {
        self.providerKeys = providerKeys
        self.transactionStatus = transactionStatus
        self.eligibleForDiscount = eligibleForDiscount
    }

    /// Parses the verify response. Throws ``OnepayAPIError`` when
    /// `data.provider_keys` is missing or malformed.
    public static func fromVerifyResponse(_ json: JSON) throws -> PaymentOptions {
        let invalid = OnepayAPIError(.invalid, "Verify response had no data.provider_keys.")
        guard let data = json["data"], data.isObject, let list = data["provider_keys"]?.arrayValue else {
            throw invalid
        }
        var keys: [ProviderKey] = []
        for item in list {
            guard item.isObject, let key = item["key"]?.stringValue,
                  !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            keys.append(ProviderKey(
                id: item["id"]?.intValue ?? 0,
                key: key,
                merchantIdentifier: item["merchant_identifier"]?.stringValue
            ))
        }
        return PaymentOptions(
            providerKeys: keys,
            transactionStatus: data["transaction_status"]?.stringValue,
            eligibleForDiscount: data["is_eligible_for_discount"]?.boolValue == true
        )
    }
}

/// A wallet shown as a tile on the methods screen.
public struct WalletProvider: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// Single letter shown when ``logoAsset`` is not set.
    public let mark: String
    /// Tile colours as 0xRRGGBB.
    public let background: UInt32
    public let foreground: UInt32
    /// Image name of the wallet logo: looked up in the SDK's bundle, then in
    /// the app's main bundle.
    public let logoAsset: String?
    /// Deep link used by "Open {wallet}" on the waiting screen.
    public let appLink: URL?
    private let _providerKey: String?

    public init(
        id: String,
        name: String,
        mark: String,
        background: UInt32,
        foreground: UInt32,
        logoAsset: String? = nil,
        appLink: URL? = nil,
        providerKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.mark = mark
        self.background = background
        self.foreground = foreground
        self.logoAsset = logoAsset
        self.appLink = appLink
        _providerKey = providerKey
    }

    /// Name of this wallet in the verify response's `provider_keys`
    /// (case-insensitive). Defaults to the upper-cased ``id``.
    public var providerKey: String { _providerKey ?? id.uppercased() }

    public static let frimi = WalletProvider(
        id: "frimi", name: "FriMi", mark: "F", background: 0xF45A1C, foreground: 0xFFFFFF,
        logoAsset: "wallet-frimi"
    )
    public static let qplus = WalletProvider(
        id: "qplus", name: "Qplus", mark: "Q", background: 0x1B2A6B, foreground: 0xFFFFFF,
        logoAsset: "wallet-qplus", providerKey: "Q-PLUS"
    )
    /// Background matches the HelaPay logo's blue (#0076FE).
    public static let helapay = WalletProvider(
        id: "helapay", name: "HelaPay", mark: "H", background: 0x0076FE, foreground: 0xFFFFFF,
        logoAsset: "wallet-helapay"
    )

    public static let defaults: [WalletProvider] = [.frimi, .qplus, .helapay]
}

/// Proof of a completed payment.
public struct PaymentReceipt: Sendable, Equatable {
    /// Onepay's id of the payment (`ipg_transaction_id`).
    public let reference: String
    public let paidAt: Date
    /// e.g. "VISA ending 4242", "FriMi wallet".
    public let paidWith: String
    public let orderId: String
    /// What the customer paid, after any card discount.
    public let amountMinor: Int
    public let currency: String
    /// What a card discount took off; 0 without one.
    public let discountMinor: Int

    public init(
        reference: String,
        paidAt: Date,
        paidWith: String,
        orderId: String,
        amountMinor: Int,
        currency: String,
        discountMinor: Int = 0
    ) {
        self.reference = reference
        self.paidAt = paidAt
        self.paidWith = paidWith
        self.orderId = orderId
        self.amountMinor = amountMinor
        self.currency = currency
        self.discountMinor = discountMinor
    }

    /// The price before the discount.
    public var amountBeforeDiscountMinor: Int { amountMinor + discountMinor }

    func with(discountMinor: Int, amountMinor: Int? = nil) -> PaymentReceipt {
        PaymentReceipt(
            reference: reference, paidAt: paidAt, paidWith: paidWith, orderId: orderId,
            amountMinor: amountMinor ?? self.amountMinor, currency: currency, discountMinor: discountMinor
        )
    }
}

/// What the sheet told the customer when the payment did not go through.
public struct PaymentFailure: Sendable, Equatable, Error {
    public let title: String
    public let message: String
    /// The SDK's own category of the failure, e.g. `rejected_by_bank`,
    /// `unconfirmed` or `session_expired`. Branch on this, not on the text.
    public let code: String?

    public init(title: String, message: String, code: String? = nil) {
        self.title = title
        self.message = message
        self.code = code
    }

    public static let unconfirmedCode = "unconfirmed"
    public static let sessionExpiredCode = "session_expired"
}

/// Final outcome returned to the host app.
public enum PaymentResult: Sendable, Equatable {
    /// Payment confirmed by Onepay.
    case success(PaymentReceipt)
    /// Declined, failed, not confirmed or the session ended.
    case failure(PaymentFailure)
    /// The customer closed the sheet before paying.
    case cancelled

    /// The payment reference of a successful payment.
    public var reference: String? {
        if case let .success(receipt) = self { return receipt.reference }
        return nil
    }
}
