import Foundation

/// A page the bank (or the card provider) renders for the customer, such as a
/// 3-D Secure challenge. Onepay shows it edge to edge inside the sheet.
public struct HostedChallenge: Sendable, Equatable {
    /// Identifies the charge so ``OnepayClient/completeHostedChallenge`` can
    /// resolve it.
    public let sessionId: String
    /// Navigation to a URL starting with this value ends the challenge.
    public let returnURL: URL
    /// Page to load. Must be https in production.
    public let url: URL?
    /// Inline page, used for the 3-D Secure form, the fake client and tests.
    public let html: String?
    /// Host shown on the right of the banner. Defaults to `url.host`.
    public let displayHost: String?

    public init(sessionId: String, returnURL: URL, url: URL? = nil, html: String? = nil, displayHost: String? = nil) {
        precondition(url != nil || html != nil, "Provide a url or html")
        self.sessionId = sessionId
        self.returnURL = returnURL
        self.url = url
        self.html = html
        self.displayHost = displayHost
    }
}

/// Terminal result of a charge.
public enum PaymentOutcome: Sendable, Equatable {
    case paid(PaymentReceipt)
    case declined(Declined)
    /// The result could not be confirmed in time. The payment may still
    /// complete, so the customer must not be invited to pay again.
    case unconfirmed
}

/// A payment that did not go through, with what to tell the customer.
public struct Declined: Sendable, Equatable {
    public let title: String
    public let message: String
    public let code: String?

    public init(title: String, message: String, code: String? = nil) {
        self.title = title
        self.message = message
        self.code = code
    }

    /// No other card can fix it: the merchant has no card gateway. The sheet
    /// then offers other payment options.
    public static let merchantUnavailableCode = "merchant_unavailable"
    /// The card service answered with an error instead of a payment result.
    public static let gatewayErrorCode = "gateway_error"
}

/// Result of submitting a card.
public enum CardChargeResult: Sendable, Equatable {
    case challengeRequired(HostedChallenge)
    /// Accepted (or finished without 3-D Secure); the result has to be
    /// fetched with ``OnepayClient/awaitPaymentResult``.
    case pending
    case finished(PaymentOutcome)
}

/// Answer to ``OnepayClient/requestWalletPayment``.
public enum WalletRequestResult: Sendable, Equatable {
    /// The request is on its way to the wallet app, or may be: when it is not
    /// certain, waiting for the result is safer than sending a second request.
    case sent
    /// Nothing was sent. Shown on the phone number screen.
    case rejected(title: String, message: String)
}

/// Backend contract used by the sheet. ``OnepayHTTPClient`` implements it
/// against the Onepay API; ``FakeOnepayClient`` runs the flow offline.
///
/// Implementations must throw nothing for business outcomes (declines are
/// returned as ``PaymentOutcome/declined(_:)``); thrown errors are shown as a
/// generic failure.
public protocol OnepayClient: Sendable {
    /// Checks `request`, creates the checkout and returns its transaction,
    /// with the client secret of the payment session.
    func startTransaction(request: PaymentRequest) async throws -> CheckoutTransaction

    /// Asks the gateway which payment options apply to `transaction`.
    func fetchPaymentOptions(transaction: CheckoutTransaction) async throws -> PaymentOptions

    /// Lists the bank card discounts. Called only when
    /// ``PaymentOptions/eligibleForDiscount`` is true.
    func fetchDiscounts(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> [CardDiscount]

    /// Applies one discount and returns the new total. Throws when it was not
    /// (or may not have been) applied.
    func applyDiscount(request: PaymentRequest, transaction: CheckoutTransaction, discount: CardDiscount) async throws -> AppliedDiscount

    /// Removes the applied discount and returns the full total in minor units.
    func resetDiscount(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> Int

    /// Asks the card provider (PAYCORP) for its hosted card page.
    func requestHostedCardPage(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> HostedChallenge

    /// Submits card details.
    func chargeCard(
        request: PaymentRequest, transaction: CheckoutTransaction, providerId: Int,
        card: CardDetails, saveCard: Bool
    ) async throws -> CardChargeResult

    /// Asks once where the transaction stands: the final outcome, or nil while
    /// it is still pending.
    func checkPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome?

    /// Waits for the final result (after ``CardChargeResult/pending``).
    func awaitPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome

    /// Called when the hosted page navigates to its return URL. The address is
    /// only a signal: implementations confirm the result with the backend.
    func completeHostedChallenge(
        request: PaymentRequest, transaction: CheckoutTransaction, challenge: HostedChallenge,
        returnedURL: URL, paidWith: String
    ) async throws -> PaymentOutcome

    /// Sends an approval request to the customer's wallet app. `phoneNational`
    /// is the number without `+94` or a leading zero, e.g. `771234567`.
    func requestWalletPayment(
        request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider, phoneNational: String
    ) async throws -> WalletRequestResult

    /// Resolves when the customer approves or declines in the wallet app, or
    /// with ``PaymentOutcome/unconfirmed`` when there is no answer within `timeout`.
    func awaitWalletApproval(
        request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider,
        paidWith: String, timeout: TimeInterval
    ) async throws -> PaymentOutcome
}
