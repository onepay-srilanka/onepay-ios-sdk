import Foundation

/// What the customer is paying for.
public struct PaymentRequest: Sendable, Equatable {
    /// Shown as "Paying {merchantName}".
    public var merchantName: String

    /// Merchant order reference, shown under the merchant name and sent to
    /// Onepay as `reference`. Must be 10-21 characters.
    public var orderId: String

    /// Amount in minor units: the decimal amount multiplied by 100.
    ///
    /// This is an integer, never a decimal. Pass `202010` for LKR 2,020.10.
    /// If you hold a decimal price, use ``init(merchantName:orderId:amount:customer:currency:merchantInitials:checkoutHash:)``.
    public var amountMinor: Int

    /// ISO 4217 currency code, one of ``supportedCurrencies``.
    public var currency: String

    /// Two letters for the merchant avatar. Derived from ``merchantName`` if nil.
    public var merchantInitials: String?

    /// Signature of this payment, made on **your server** with your hash salt.
    /// Required by the Onepay backend. The salt itself never goes into the app.
    public var checkoutHash: String?

    /// Customer details sent to Onepay when the checkout is created.
    public var customer: CustomerInfo

    public init(
        merchantName: String,
        orderId: String,
        amountMinor: Int,
        customer: CustomerInfo,
        currency: String = "LKR",
        merchantInitials: String? = nil,
        checkoutHash: String? = nil
    ) {
        self.merchantName = merchantName
        self.orderId = orderId
        self.amountMinor = amountMinor
        self.customer = customer
        self.currency = currency
        self.merchantInitials = merchantInitials
        self.checkoutHash = checkoutHash
    }

    /// Builds a request from a decimal `amount` such as `2020.10`, rounding to
    /// the nearest minor unit (`202010`). `Decimal` avoids the binary
    /// floating-point errors of `price * 100`.
    public init(
        merchantName: String,
        orderId: String,
        amount: Decimal,
        customer: CustomerInfo,
        currency: String = "LKR",
        merchantInitials: String? = nil,
        checkoutHash: String? = nil
    ) {
        var scaled = amount * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        self.init(
            merchantName: merchantName,
            orderId: orderId,
            amountMinor: NSDecimalNumber(decimal: rounded).intValue,
            customer: customer,
            currency: currency,
            merchantInitials: merchantInitials,
            checkoutHash: checkoutHash
        )
    }

    /// Currencies the checkout API accepts.
    public static let supportedCurrencies: [String] = [
        "LKR", "USD", "AUD", "JPY", "EUR", "GBP", "SGD", "INR", "CAD", "CHF",
    ]

    /// Largest amount the checkout API accepts, in minor units: 99,999,999.99.
    public static let maxAmountMinor = 9_999_999_999

    /// Smallest amount for LKR, in minor units: 100.00.
    public static let minAmountMinorLKR = 10_000

    /// Smallest amount for every other currency, in minor units: 1.00.
    public static let minAmountMinor = 100

    public static func minAmountMinor(for currency: String) -> Int {
        currency == "LKR" ? minAmountMinorLKR : minAmountMinor
    }

    public static let minOrderIdLength = 10
    public static let maxOrderIdLength = 21

    /// Problems that would make the checkout API reject this request, worded
    /// like the API's own errors. Empty when the request is valid.
    public func validate() -> [String] {
        Self.validateFields(orderId: orderId, amountMinor: amountMinor, currency: currency)
            + customer.validate()
    }

    /// Problems with ``checkoutHash``. Checked by ``OnepayHTTPClient`` only:
    /// demos and tests with a fake client need no hash.
    public func validateHash() -> [String] {
        guard let hash = checkoutHash, !hash.isEmpty else {
            return ["checkoutHash: This field is required. Create it on your server."]
        }
        if hash.count != 64 || !hash.allSatisfy(\.isHexDigit) {
            return ["checkoutHash: Must be 64 hex characters."]
        }
        return []
    }

    /// The amount, currency and `orderId` rules of ``validate()`` for raw values.
    public static func validateFields(orderId: String, amountMinor: Int, currency: String) -> [String] {
        var problems: [String] = []
        if !supportedCurrencies.contains(currency) {
            problems.append(
                "currency: \"\(currency)\" is not supported. Use one of \(supportedCurrencies.joined(separator: ", "))."
            )
        } else if amountMinor < minAmountMinor(for: currency) {
            problems.append("amount: For \(currency), the minimum value is \(minAmountMinor(for: currency) / 100).")
        }
        if amountMinor > maxAmountMinor {
            problems.append("amount: The maximum value is 99,999,999.99.")
        }
        if orderId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append("orderId: This field may not be blank.")
        } else if orderId.count < minOrderIdLength || orderId.count > maxOrderIdLength {
            problems.append("orderId: Must be \(minOrderIdLength)-\(maxOrderIdLength) characters (got \(orderId.count)).")
        }
        return problems
    }

    /// Two letters for the merchant avatar.
    public var initials: String {
        if let given = merchantInitials, !given.isEmpty { return given.uppercased() }
        let words = merchantName.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
        let letters = String(words.compactMap(\.first))
        return String(letters.prefix(2)).uppercased()
    }
}

/// Customer details for the create-checkout call.
public struct CustomerInfo: Sendable, Equatable {
    public var firstName: String
    public var lastName: String
    /// International format, e.g. `+94771234567`.
    public var phone: String
    public var email: String

    public init(firstName: String, lastName: String, phone: String, email: String) {
        self.firstName = firstName
        self.lastName = lastName
        self.phone = phone
        self.email = email
    }

    /// Problems that would make the checkout API reject these details.
    public func validate() -> [String] {
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var problems: [String] = []
        if blank(firstName) { problems.append("customer.firstName: This field may not be blank.") }
        if blank(lastName) { problems.append("customer.lastName: This field may not be blank.") }
        if blank(phone) { problems.append("customer.phone: This field may not be blank.") }
        if blank(email) {
            problems.append("customer.email: This field may not be blank.")
        } else if !Self.isEmail(email.trimmingCharacters(in: .whitespacesAndNewlines)) {
            problems.append("customer.email: Enter a valid email address.")
        }
        return problems
    }

    /// `^[^@\s]+@[^@\s]+\.[^@\s]+$`
    static func isEmail(_ s: String) -> Bool {
        s.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }
}

/// Card details collected by the sheet. Never log or persist this value.
public struct CardDetails: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Keeps `dump` and the debugger from showing the number or CVV.
    public var customMirror: Mirror { Mirror(self, children: ["last4": last4]) }

    public var number: String
    public var expiryMonth: Int
    public var expiryYear: Int
    public var cvv: String
    public var holderName: String?

    public init(number: String, expiryMonth: Int, expiryYear: Int, cvv: String, holderName: String? = nil) {
        self.number = number
        self.expiryMonth = expiryMonth
        self.expiryYear = expiryYear
        self.cvv = cvv
        self.holderName = holderName
    }

    public var last4: String { String(number.suffix(4)) }

    public var description: String { "CardDetails(••••\(last4))" }
    public var debugDescription: String { description }
}
