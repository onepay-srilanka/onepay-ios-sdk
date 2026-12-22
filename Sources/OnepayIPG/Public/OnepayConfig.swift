import Foundation
import UIKit

/// SDK configuration for one payment.
public struct OnepayConfig {
    /// Backend the SDK talks to. Use `.sandbox` while integrating and
    /// `.production` for live payments.
    public var environment: OnepayEnvironment

    /// Merchant app id issued by Onepay.
    public var appId: String?

    /// Merchant app token issued by Onepay.
    public var appToken: String?

    /// Identifies this app to Onepay without sending its bundle id. Made on
    /// your server from the bundle id with your hash salt; the salt itself
    /// must never go into the app.
    public var identityHash: String?

    /// Replaces the backend, e.g. with ``FakeOnepayClient`` for demos and UI
    /// tests. When nil an ``OnepayHTTPClient`` is built from the credentials.
    public var client: OnepayClient?

    /// Light, dark, or follow the presenting view controller.
    public var themeMode: OnepayThemeMode

    /// Override the colours. When nil the built-in light or dark theme is used
    /// according to ``themeMode``.
    public var theme: OnepayTheme?

    /// Wallet tiles shown under the card row (three fit the grid).
    public var wallets: [WalletProvider]

    /// How long the customer has to approve in their wallet app, in seconds.
    public var walletApprovalTimeout: TimeInterval

    /// The success screen closes itself after this delay. Nil keeps it open.
    public var successAutoCloseDelay: TimeInterval?

    /// The failed screen closes itself after this delay. Nil keeps it open. A
    /// payment that could not be confirmed always stays open.
    public var failureAutoCloseDelay: TimeInterval?

    /// Logs requests and responses to the unified log (subsystem
    /// `lk.onepay.ipg`) with secrets redacted. On in debug builds by default.
    public var debugLogs: Bool

    /// Shows "Save receipt" on the success screen when set.
    public var onSaveReceipt: (@MainActor (PaymentReceipt) -> Void)?

    /// Shows the "Save this card with Onepay" toggle.
    public var allowCardSaving: Bool

    public init(
        environment: OnepayEnvironment = .sandbox,
        appId: String? = nil,
        appToken: String? = nil,
        identityHash: String? = nil,
        client: OnepayClient? = nil,
        themeMode: OnepayThemeMode = .system,
        theme: OnepayTheme? = nil,
        wallets: [WalletProvider] = WalletProvider.defaults,
        walletApprovalTimeout: TimeInterval = 120,
        successAutoCloseDelay: TimeInterval? = 4,
        failureAutoCloseDelay: TimeInterval? = 6,
        debugLogs: Bool = OnepayConfig.isDebugBuild,
        onSaveReceipt: (@MainActor (PaymentReceipt) -> Void)? = nil,
        allowCardSaving: Bool = false
    ) {
        self.environment = environment
        self.appId = appId
        self.appToken = appToken
        self.identityHash = identityHash
        self.client = client
        self.themeMode = themeMode
        self.theme = theme
        self.wallets = wallets
        self.walletApprovalTimeout = walletApprovalTimeout
        self.successAutoCloseDelay = successAutoCloseDelay
        self.failureAutoCloseDelay = failureAutoCloseDelay
        self.debugLogs = debugLogs
        self.onSaveReceipt = onSaveReceipt
        self.allowCardSaving = allowCardSaving
    }

    public static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// The supplied ``client``, or an HTTP client built from the credentials.
    /// Throws a configuration error when credentials are missing.
    @MainActor
    func makeClient() throws -> OnepayClient {
        if let client { return client }
        guard let appId, let appToken, let identityHash else {
            throw OnepayAPIError(.configuration, "appId, appToken and identityHash are required.")
        }
        let bounds = UIScreen.main.bounds
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        return OnepayHTTPClient(
            environment: environment,
            appId: appId,
            appToken: appToken,
            identityHash: identityHash,
            debugLogs: debugLogs,
            deviceInfo: { DeviceInfo.current(screenWidth: width, screenHeight: height) }
        )
    }

    var settings: PaymentSettings {
        PaymentSettings(
            wallets: wallets,
            walletApprovalTimeout: walletApprovalTimeout,
            successAutoCloseDelay: successAutoCloseDelay,
            failureAutoCloseDelay: failureAutoCloseDelay,
            allowCardSaving: allowCardSaving
        )
    }
}

/// Stands in for a missing backend so the sheet can show the configuration
/// error the same way as any other loading failure.
struct MisconfiguredClient: OnepayClient {
    let error: OnepayAPIError

    func startTransaction(request: PaymentRequest) async throws -> CheckoutTransaction { throw error }
    func fetchPaymentOptions(transaction: CheckoutTransaction) async throws -> PaymentOptions { throw error }
    func fetchDiscounts(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> [CardDiscount] { throw error }
    func applyDiscount(request: PaymentRequest, transaction: CheckoutTransaction, discount: CardDiscount) async throws -> AppliedDiscount { throw error }
    func resetDiscount(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> Int { throw error }
    func requestHostedCardPage(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> HostedChallenge { throw error }
    func chargeCard(request: PaymentRequest, transaction: CheckoutTransaction, providerId: Int, card: CardDetails, saveCard: Bool) async throws -> CardChargeResult { throw error }
    func checkPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome? { throw error }
    func awaitPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome { throw error }
    func completeHostedChallenge(request: PaymentRequest, transaction: CheckoutTransaction, challenge: HostedChallenge, returnedURL: URL, paidWith: String) async throws -> PaymentOutcome { throw error }
    func requestWalletPayment(request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider, phoneNational: String) async throws -> WalletRequestResult { throw error }
    func awaitWalletApproval(request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider, paidWith: String, timeout: TimeInterval) async throws -> PaymentOutcome { throw error }
}
