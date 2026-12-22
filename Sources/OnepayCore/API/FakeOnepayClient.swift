import Foundation

/// In-memory client for demos, previews and UI tests. A card goes through a
/// mock bank page, wallets wait for "approval", and every payment ends paid
/// (or declined when ``outcomeSuccess`` is false). Never use it in a release
/// build.
///
/// ```swift
/// OnepayConfig(client: FakeOnepayClient())
/// OnepayConfig(client: FakeOnepayClient(cardDiscounts: true))  // with offers
/// OnepayConfig(client: FakeOnepayClient(sessionLifetime: 120)) // short session
/// ```
public final class FakeOnepayClient: OnepayClient, @unchecked Sendable {
    private let lock = NSLock()
    private var state = State()

    private struct State {
        var outcomeSuccess: Bool
        var cardDiscounts: Bool
        var failLoad: Bool
        var chargePending: Bool
        var sessionLifetime: TimeInterval?
        var hostedPageError: OnepayAPIError?
        var discountsError: OnepayAPIError?
        var applyDiscountError: OnepayAPIError?
        var resetDiscountError: OnepayAPIError?
        var walletRequestResult: WalletRequestResult = .sent
        var walletRequestError: OnepayAPIError?
        var statusChecks: [PaymentOutcome?] = []
        var discountCalls: [String] = []
        var discountedMinor: Int?

        init() {
            outcomeSuccess = true
            cardDiscounts = false
            failLoad = false
            chargePending = false
        }
    }

    public let processingDelay: TimeInterval
    public let walletApprovalDelay: TimeInterval
    public let networkDelay: TimeInterval
    public let loadDelay: TimeInterval
    public let hostedPageDelay: TimeInterval?
    public let discountsDelay: TimeInterval?
    /// What the verify call reports. Includes `KOKOPAY`, which the SDK
    /// ignores. Use `PAYCORP` instead of `MASTERCARD` for the hosted card flow.
    public let providerKeys: [String]
    let clock: OnepayClock

    public static let defaultProviderKeys = ["MASTERCARD", "FRIMI", "HELAPAY", "Q-PLUS", "KOKOPAY"]
    static let returnURL = URL(string: "onepay-fake://return")!

    public init(
        outcomeSuccess: Bool = true,
        processingDelay: TimeInterval = 2.2,
        walletApprovalDelay: TimeInterval = 5,
        networkDelay: TimeInterval = 0.3,
        loadDelay: TimeInterval = 0,
        failLoad: Bool = false,
        hostedPageDelay: TimeInterval? = nil,
        chargePending: Bool = false,
        providerKeys: [String] = FakeOnepayClient.defaultProviderKeys,
        cardDiscounts: Bool = false,
        discountsDelay: TimeInterval? = nil,
        sessionLifetime: TimeInterval? = nil,
        clock: OnepayClock = SystemClock()
    ) {
        self.processingDelay = processingDelay
        self.walletApprovalDelay = walletApprovalDelay
        self.networkDelay = networkDelay
        self.loadDelay = loadDelay
        self.hostedPageDelay = hostedPageDelay
        self.discountsDelay = discountsDelay
        self.providerKeys = providerKeys
        self.clock = clock
        state.outcomeSuccess = outcomeSuccess
        state.failLoad = failLoad
        state.chargePending = chargePending
        state.cardDiscounts = cardDiscounts
        state.sessionLifetime = sessionLifetime
    }

    private func with<T>(_ body: (inout State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }

    // MARK: Knobs for tests and demos

    /// When false every payment ends declined.
    public var outcomeSuccess: Bool {
        get { with { $0.outcomeSuccess } }
        set { with { $0.outcomeSuccess = newValue } }
    }
    /// When true the payment is eligible for the sample bank card discounts.
    public var cardDiscounts: Bool {
        get { with { $0.cardDiscounts } }
        set { with { $0.cardDiscounts = newValue } }
    }
    /// When true, ``startTransaction`` fails with a network error.
    public var failLoad: Bool {
        get { with { $0.failLoad } }
        set { with { $0.failLoad = newValue } }
    }
    /// When true, ``chargeCard`` reports the payment as accepted with the
    /// result to follow, instead of showing the bank page.
    public var chargePending: Bool {
        get { with { $0.chargePending } }
        set { with { $0.chargePending = newValue } }
    }
    /// How long each payment session lasts, in seconds. Nil never ends it.
    public var sessionLifetime: TimeInterval? {
        get { with { $0.sessionLifetime } }
        set { with { $0.sessionLifetime = newValue } }
    }
    public var hostedPageError: OnepayAPIError? {
        get { with { $0.hostedPageError } }
        set { with { $0.hostedPageError = newValue } }
    }
    public var discountsError: OnepayAPIError? {
        get { with { $0.discountsError } }
        set { with { $0.discountsError = newValue } }
    }
    public var applyDiscountError: OnepayAPIError? {
        get { with { $0.applyDiscountError } }
        set { with { $0.applyDiscountError = newValue } }
    }
    public var resetDiscountError: OnepayAPIError? {
        get { with { $0.resetDiscountError } }
        set { with { $0.resetDiscountError = newValue } }
    }
    public var walletRequestResult: WalletRequestResult {
        get { with { $0.walletRequestResult } }
        set { with { $0.walletRequestResult = newValue } }
    }
    public var walletRequestError: OnepayAPIError? {
        get { with { $0.walletRequestError } }
        set { with { $0.walletRequestError = newValue } }
    }
    /// Answers for ``checkPaymentResult``, one per call; nil means pending.
    public var statusChecks: [PaymentOutcome?] {
        get { with { $0.statusChecks } }
        set { with { $0.statusChecks = newValue } }
    }
    /// Discount calls made, in order: `list`, `apply <id>`, `reset`.
    public var discountCalls: [String] { with { $0.discountCalls } }

    // MARK: OnepayClient

    private func outcome(_ r: PaymentRequest, _ paidWith: String) -> PaymentOutcome {
        guard outcomeSuccess else {
            return .declined(Declined(
                title: "Your bank declined this card",
                message: "No money was taken. The card may have a limit or online payments turned off. "
                    + "You can start a new payment from the merchant.",
                code: "declined"
            ))
        }
        return .paid(PaymentReceipt(
            reference: "OP-7K2M-91D", paidAt: clock.now, paidWith: paidWith,
            orderId: r.orderId, amountMinor: r.amountMinor, currency: r.currency
        ))
    }

    private func pause(_ seconds: TimeInterval) async throws {
        if seconds > 0 { try await clock.sleep(seconds: seconds) }
    }

    public func startTransaction(request: PaymentRequest) async throws -> CheckoutTransaction {
        with { $0.discountedMinor = nil }
        try await pause(loadDelay)
        if failLoad { throw OnepayAPIError(.network, "Fake network failure.") }
        return CheckoutTransaction(
            ipgTransactionId: "FAKE-IPG-TXN", clientSecret: "ocs_fake",
            identityHash: "fake-identity-hash", sessionLifetime: sessionLifetime
        )
    }

    public func fetchPaymentOptions(transaction: CheckoutTransaction) async throws -> PaymentOptions {
        PaymentOptions(
            providerKeys: providerKeys.enumerated().map { ProviderKey(id: $0.offset + 1, key: $0.element) },
            transactionStatus: "PENDING",
            eligibleForDiscount: cardDiscounts
        )
    }

    /// Made-up banks and offers.
    static func sampleDiscounts(_ amountMinor: Int) -> [CardDiscount] {
        let offers: [(String, String, String, String, Double, [String])] = [
            ("sample", "Sample Bank", "VISA", "CREDIT", 15, ["424242", "411111"]),
            ("harbour", "Harbour Bank", "MASTERCARD", "CREDIT", 10, ["52345678", "555555"]),
            ("hill", "Hill Country Bank", "AMEX", "CREDIT", 10, ["378282"]),
            ("lagoon", "Lagoon Bank", "VISA", "DEBIT", 5, ["400005"]),
        ]
        return offers.enumerated().map { i, o in
            CardDiscount(
                discountId: o.0, bankName: o.1, percentage: o.4,
                amountBeforeMinor: amountMinor,
                amountAfterMinor: Int((Double(amountMinor) * (100 - o.4) / 100).rounded()),
                bankId: i, bins: o.5, cardType: o.3, paymentMethod: o.2
            )
        }
    }

    public func fetchDiscounts(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> [CardDiscount] {
        with { $0.discountCalls.append("list") }
        try await pause(discountsDelay ?? networkDelay)
        if let error = discountsError { throw error }
        return Self.sampleDiscounts(request.amountMinor)
    }

    public func applyDiscount(request: PaymentRequest, transaction: CheckoutTransaction, discount: CardDiscount) async throws -> AppliedDiscount {
        with { $0.discountCalls.append("apply \(discount.discountId)") }
        try await pause(networkDelay)
        if let error = applyDiscountError { throw error }
        with { $0.discountedMinor = discount.amountAfterMinor }
        return AppliedDiscount(
            discountId: discount.discountId, totalPayableMinor: discount.amountAfterMinor,
            discountMinor: discount.amountBeforeMinor - discount.amountAfterMinor,
            percentage: discount.percentage, bins: discount.bins
        )
    }

    public func resetDiscount(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> Int {
        with { $0.discountCalls.append("reset") }
        try await pause(networkDelay)
        if let error = resetDiscountError { throw error }
        with { $0.discountedMinor = nil }
        return request.amountMinor
    }

    public func requestHostedCardPage(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> HostedChallenge {
        try await pause(hostedPageDelay ?? networkDelay)
        if let error = hostedPageError { throw error }
        return HostedChallenge(sessionId: "fake-session", returnURL: Self.returnURL, html: bankHTML(request), displayHost: "paycorp.example")
    }

    public func chargeCard(
        request: PaymentRequest, transaction: CheckoutTransaction, providerId: Int, card: CardDetails, saveCard: Bool
    ) async throws -> CardChargeResult {
        try await pause(networkDelay)
        if chargePending { return .pending }
        return .challengeRequired(HostedChallenge(
            sessionId: "fake-session", returnURL: Self.returnURL, html: bankHTML(request), displayHost: "acs.samplebank.lk"
        ))
    }

    public func checkPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome? {
        with { s in s.statusChecks.isEmpty ? nil : s.statusChecks.removeFirst() }
    }

    public func awaitPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome {
        try await pause(processingDelay)
        return outcome(request, paidWith)
    }

    public func completeHostedChallenge(
        request: PaymentRequest, transaction: CheckoutTransaction, challenge: HostedChallenge, returnedURL: URL, paidWith: String
    ) async throws -> PaymentOutcome {
        try await pause(processingDelay)
        let status = URLComponents(url: returnedURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "status" })?.value
        if status == "cancelled" {
            return .declined(Declined(
                title: "Payment not approved", message: "You cancelled on your bank’s page. No money was taken.", code: "cancelled"
            ))
        }
        return outcome(request, paidWith)
    }

    public func requestWalletPayment(
        request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider, phoneNational: String
    ) async throws -> WalletRequestResult {
        try await pause(networkDelay)
        if let error = walletRequestError { throw error }
        return walletRequestResult
    }

    public func awaitWalletApproval(
        request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider, paidWith: String, timeout: TimeInterval
    ) async throws -> PaymentOutcome {
        if walletApprovalDelay > timeout {
            try await pause(timeout)
            return .unconfirmed
        }
        try await pause(walletApprovalDelay)
        return outcomeSuccess ? outcome(request, paidWith) : .declined(WalletMessages.failed(wallet))
    }

    private func bankHTML(_ r: PaymentRequest) -> String {
        let minor = with { $0.discountedMinor } ?? r.amountMinor
        let amount = String(format: "%.2f", Double(minor) / 100)
        let merchant = OnepayHTTPClient.escapeAttribute(r.merchantName)
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>body{margin:0;padding:24px;font-family:Arial,sans-serif;color:#222;background:#F1F5F2}
        h1{font-size:18px;margin:0 0 14px}p{font-size:13px;line-height:1.45;color:#444;margin:0 0 14px}
        label{display:block;font-size:12px;color:#444}input{display:block;box-sizing:border-box;width:100%;height:46px;margin:6px 0 14px;border:1px solid #BBB;border-radius:4px;padding:0 12px;font-size:16px}
        a{display:block;box-sizing:border-box;text-align:center;line-height:46px;height:46px;border-radius:4px;text-decoration:none;font-size:15px;font-weight:700}
        .go{background:#1D3B8B;color:#fff}.no{color:#1D3B8B;text-decoration:underline;font-weight:400;font-size:14px;margin-top:6px}</style></head>
        <body><h1>Sample Bank secure checkout</h1>
        <p>A one-time password was sent to the mobile number ending 4471. Enter it to approve \(r.currency) \(amount) to \(merchant).</p>
        <label>One-time password<input inputmode="numeric" placeholder="6 digits"></label>
        <a class="go" href="onepay-fake://return?status=approved">Confirm</a>
        <a class="no" href="onepay-fake://return?status=cancelled">Cancel</a></body></html>
        """
    }
}
