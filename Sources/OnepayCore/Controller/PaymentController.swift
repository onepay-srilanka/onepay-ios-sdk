import Combine
import Foundation

/// Steps of the journey.
public enum PaymentStep: Sendable {
    case methods, discounts, card, hosted, wallet, walletWait, processing, success, failed
}

/// Progress of creating the checkout and loading the gateway's options.
public enum LoadState: Sendable { case loading, ready, error }

/// Progress of loading the eligible card discounts.
public enum DiscountsState: Sendable { case idle, loading, ready, error }

/// What the discounts step or the card step says went wrong.
public enum DiscountProblem: Sendable { case notApplied, notRemoved }

/// Whether the backend holds a discount on this transaction.
enum ServerDiscount {
    case none, applied
    /// A call ended without a clear answer. The total is not known, so
    /// nothing may be paid until a reset confirms it.
    case unknown
}

/// Timing and options of one payment, from `OnepayConfig`.
public struct PaymentSettings: Sendable {
    public var wallets: [WalletProvider]
    public var walletApprovalTimeout: TimeInterval
    public var successAutoCloseDelay: TimeInterval?
    public var failureAutoCloseDelay: TimeInterval?
    public var allowCardSaving: Bool

    public init(
        wallets: [WalletProvider] = WalletProvider.defaults,
        walletApprovalTimeout: TimeInterval = 120,
        successAutoCloseDelay: TimeInterval? = 4,
        failureAutoCloseDelay: TimeInterval? = 6,
        allowCardSaving: Bool = false
    ) {
        self.wallets = wallets
        self.walletApprovalTimeout = walletApprovalTimeout
        self.successAutoCloseDelay = successAutoCloseDelay
        self.failureAutoCloseDelay = failureAutoCloseDelay
        self.allowCardSaving = allowCardSaving
    }
}

/// Drives the sheet. Holds no views; fully unit-testable.
@MainActor
public final class PaymentController: ObservableObject {
    public let request: PaymentRequest
    public let client: OnepayClient
    public let settings: PaymentSettings
    let clock: OnepayClock

    public init(request: PaymentRequest, client: OnepayClient, settings: PaymentSettings = PaymentSettings(),
                clock: OnepayClock = SystemClock()) {
        self.request = request
        self.client = client
        self.settings = settings
        self.clock = clock
    }

    // MARK: Result

    /// Set once, when the sheet is to close.
    @Published public private(set) var result: PaymentResult?
    private var waiters: [CheckedContinuation<PaymentResult, Never>] = []

    /// Resolves once with the outcome when the sheet closes.
    public func waitForResult() async -> PaymentResult {
        if let result { return result }
        return await withCheckedContinuation { waiters.append($0) }
    }

    private func complete(_ value: PaymentResult) {
        guard result == nil else { return }
        result = value
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(returning: value) }
    }

    @Published public private(set) var step: PaymentStep = .methods

    // MARK: Checkout loading

    @Published public private(set) var loadState: LoadState = .loading
    /// Why loading failed; set while ``loadState`` is `.error`.
    @Published public private(set) var loadError: OnepayAPIError?
    public private(set) var transaction: CheckoutTransaction?
    public private(set) var paymentOptions: PaymentOptions?
    /// The methods to offer. Empty until ``loadState`` is `.ready`.
    @Published public private(set) var methods = PaymentMethods(cardFlow: nil, wallets: [])

    public var methodsReady: Bool { loadState == .ready }

    // MARK: Form state (cleared when the sheet closes)

    @Published public var cardNumber = ""
    @Published public var expiry = ""
    @Published public var cvv = ""
    @Published public var holderName = ""
    @Published public var saveCard = true
    @Published public var phone = "" {
        didSet { if phone != oldValue { walletProblem = nil } }
    }

    @Published public private(set) var wallet: WalletProvider = .frimi
    @Published public private(set) var challenge: HostedChallenge?
    @Published public private(set) var processingWith = ""
    /// True while the provider's hosted card page is being requested.
    @Published private var openingCardPage = false

    /// How long the card page request may take before the sheet says it is slow.
    public static let slowRequestHint: TimeInterval = 8
    /// The request has taken longer than usual; the screen offers to cancel.
    @Published public private(set) var processingSlow = false

    public var processingTitle: String {
        openingCardPage ? "Opening the secure card page" : "Confirming with \(processingWith)"
    }

    /// Only the card page request can be abandoned; a charge in flight cannot.
    public var canCancelProcessing: Bool { step == .processing && openingCardPage }

    @Published public private(set) var paidWith = ""
    @Published public private(set) var receipt: PaymentReceipt?

    public private(set) var failedAt = Date()
    @Published public private(set) var failureTitle = ""
    @Published public private(set) var failureMessage = ""
    @Published public private(set) var failureCode: String?
    @Published public private(set) var recoverableFailure = false
    /// Which screen "Try again" returns to after a failure.
    @Published public private(set) var retryStep: PaymentStep = .methods
    @Published public private(set) var countdownSeconds = 0

    private var watchTask: Task<Void, Never>?
    private var slowTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var autoCloseTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?

    // MARK: Payment session

    /// How long before the end the sheet warns that the session is ending.
    public static let sessionWarningLead: TimeInterval = 60
    /// The session is treated as over this much before the backend's expiry,
    /// so a payment started in its last seconds still reaches the backend.
    public static let sessionSafetyMargin: TimeInterval = 15

    private var sessionEndsAt: Date?
    private var sessionTask: Task<Void, Never>?
    @Published public private(set) var sessionEnded = false
    @Published public private(set) var sessionSecondsLeft = 0

    /// The session ends within ``sessionWarningLead``; the sheet shows a warning.
    public var sessionEndingSoon: Bool {
        !sessionEnded && sessionEndsAt != nil && Double(sessionSecondsLeft) <= Self.sessionWarningLead
            && step != .success && step != .failed
    }

    private var generation = 0
    private var loadGeneration = 0
    private var closed: Bool { result != nil }

    // MARK: Derived

    public var brand: CardBrand? { CardBrand.detect(cardNumber) }

    public var cardComplete: Bool {
        digitsOnly(cardNumber).count >= 15 && passesLuhn(cardNumber) && isExpiryValid(expiry, now: clock.now)
            && digitsOnly(cvv).count >= (brand == .amex ? 4 : 3)
            // The card service rejects a payment without a name on the card.
            && !holderName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    public var phoneComplete: Bool { phoneNational.count == 9 }

    public var cardLabel: String {
        let d = digitsOnly(cardNumber)
        let name = brand?.label ?? "Card"
        return d.count >= 4 ? "\(name) ending \(d.suffix(4))" : name
    }

    public var canClose: Bool { step == .methods || step == .success || step == .failed }

    public var canGoBack: Bool {
        step == .card || step == .discounts || (step == .wallet && !walletSending)
    }

    // MARK: Lifecycle

    /// Creates the checkout and loads the payment options.
    public func start() {
        guard loadTask == nil else { return }
        loadCheckout()
    }

    private func loadCheckout() {
        loadGeneration += 1
        let gen = loadGeneration
        loadError = nil
        loadState = .loading
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let created = try await client.startTransaction(request: request)
                guard !closed, gen == loadGeneration else { return }
                let options = try await client.fetchPaymentOptions(transaction: created)
                guard !closed, gen == loadGeneration else { return }
                transaction = created
                startSessionClock(created.sessionLifetime)
                paymentOptions = options
                methods = PaymentMethods.resolve(options.providerKeys, supportedWallets: settings.wallets)
                loadState = .ready
                // In the background, so the list is usually there when opened.
                if eligibleForDiscount { loadDiscounts() }
            } catch {
                guard !closed, gen == loadGeneration, !(error is CancellationError) else { return }
                loadError = error as? OnepayAPIError
                    ?? OnepayAPIError(.invalid, "Unexpected error while loading the checkout.")
                loadState = .error
            }
        }
    }

    /// "Try again" on the loading error.
    public func retryLoad() {
        guard loadState == .error else { return }
        loadCheckout()
    }

    private func go(_ next: PaymentStep) {
        if sessionEnded && Self.startsAPayment(next) {
            // Nothing more can be paid in this session.
            endSession()
            return
        }
        cancelTimers()
        processingSlow = false
        if next != .processing { openingCardPage = false }
        step = next
    }

    private func cancelTimers() {
        for task in [watchTask, slowTask, countdownTask, autoCloseTask] { task?.cancel() }
        watchTask = nil
        slowTask = nil
        countdownTask = nil
        autoCloseTask = nil
    }

    /// Runs `body` on the main actor after `seconds`, unless cancelled.
    private func after(_ seconds: TimeInterval, _ body: @escaping @MainActor (PaymentController) -> Void) -> Task<Void, Never> {
        let clock = self.clock
        return Task { [weak self] in
            do { try await clock.sleep(seconds: seconds) } catch { return }
            guard let self, !Task.isCancelled else { return }
            body(self)
        }
    }

    // MARK: Payment session

    private func startSessionClock(_ lifetime: TimeInterval?) {
        sessionTask?.cancel()
        sessionTask = nil
        sessionEnded = false
        sessionEndsAt = nil
        guard let lifetime else { return }
        sessionEndsAt = clock.now.addingTimeInterval(lifetime - Self.sessionSafetyMargin)
        tickSession()
        if sessionEnded { return }
        let clock = self.clock
        sessionTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(seconds: 1) } catch { return }
                guard let self else { return }
                self.tickSession()
                if self.sessionEnded || self.closed { return }
            }
        }
    }

    private func tickSession() {
        guard let endsAt = sessionEndsAt, !sessionEnded, !closed else { return }
        let left = endsAt.timeIntervalSince(clock.now)
        if left <= 0 {
            sessionTask?.cancel()
            sessionTask = nil
            sessionEnded = true
            sessionSecondsLeft = 0
            // A payment under way finishes on its own; the sheet closes after it.
            if !paymentInFlight { endSession() }
            return
        }
        let seconds = Int(left.rounded(.up))
        if seconds != sessionSecondsLeft { sessionSecondsLeft = seconds }
    }

    /// A charge, a bank page or a wallet approval is under way, or its result
    /// is on screen. Closing now would hide how the payment ended.
    private var paymentInFlight: Bool {
        switch step {
        case .processing: return !openingCardPage
        case .hosted, .walletWait, .success, .failed: return true
        case .wallet: return walletSending
        default: return false
        }
    }

    private static func startsAPayment(_ step: PaymentStep) -> Bool {
        switch step {
        case .methods, .discounts, .card, .wallet: return true
        default: return false
        }
    }

    /// Closes the sheet with `session_expired`.
    private func endSession() {
        guard !closed else { return }
        failedAt = clock.now
        failureTitle = "Payment session ended"
        failureMessage = "Your payment session has ended. Please start the payment again."
        failureCode = PaymentFailure.sessionExpiredCode
        step = .failed
        close()
    }

    // MARK: Navigation

    public func goToCard() {
        guard methods.cardFlow == .own else { return }
        go(.card)
    }

    /// The "Debit or credit card" row: the sheet's own form, or the
    /// provider's hosted page.
    public func openCard() {
        switch methods.cardFlow {
        case .own?: goToCard()
        case .hosted?: startHostedCard()
        case nil: break
        }
    }

    /// The "Visa or Mastercard" row, shown next to the Amex one.
    public func openHostedCard() {
        guard methods.splitCard else { return }
        startHostedCard()
    }

    /// Back to the payment options. A discount belongs to the card path, so it
    /// is removed first: wallets always charge the full amount.
    public func goToMethods() async {
        await withoutDiscount { c in
            c.generation += 1
            c.go(.methods)
        }
    }

    public func back() async {
        if discountBusy || walletSending { return }
        if step == .card && serverDiscount != .none {
            go(.discounts)
            return
        }
        await goToMethods()
    }

    // MARK: Card discounts

    @Published public private(set) var discountsState: DiscountsState = .idle
    @Published public private(set) var discounts: [CardDiscount] = []
    /// The offer the customer chose; set while its discount is applied.
    @Published public private(set) var offer: CardDiscount?
    @Published private var applied: AppliedDiscount?
    public var hasDiscount: Bool { applied != nil }

    public func isApplied(_ discount: CardDiscount) -> Bool {
        hasDiscount && serverDiscount == .applied && offer?.discountId == discount.discountId
    }

    @Published var serverDiscount: ServerDiscount = .none
    private var resetTotalMinor: Int?
    /// The offer whose apply call is running.
    @Published public private(set) var applyingDiscountId: String?
    @Published public private(set) var resettingDiscount = false
    public var discountBusy: Bool { applyingDiscountId != nil || resettingDiscount }
    @Published public private(set) var discountProblem: DiscountProblem?

    /// The price without a discount.
    public var fullAmountMinor: Int { resetTotalMinor ?? request.amountMinor }
    /// What the customer pays now. Always the backend's total.
    public var payableMinor: Int { applied?.totalPayableMinor ?? fullAmountMinor }
    public var savedMinor: Int { applied?.discountMinor ?? 0 }
    public var discountPercentLabel: String { formatPercent(applied?.percentage ?? offer?.percentage ?? 0) }

    /// PAYCORP checkouts are never eligible: the card is typed on the
    /// provider's page, where it cannot be matched to the offer.
    private var eligibleForDiscount: Bool {
        (paymentOptions?.eligibleForDiscount ?? false) && methods.cardFlow == .own && !methods.splitCard
    }

    /// Whether to show the way to the discounts; not once the list came back empty.
    public var discountsOffered: Bool {
        eligibleForDiscount && !(discountsState == .ready && discounts.isEmpty)
    }

    /// The largest percentage on offer, once the list is loaded.
    public var topDiscountPercent: String? {
        discounts.map(\.percentage).max().map(formatPercent)
    }

    /// Whether the typed card may pay at the lower price.
    public var cardMatch: DiscountCardMatch {
        guard let applied else { return .unchecked }
        return matchDiscountCard(cardNumber, bins: applied.bins.isEmpty ? offer?.bins ?? [] : applied.bins)
    }

    /// The form is complete, the card fits the discount and the total is certain.
    public var canPayCard: Bool {
        cardComplete && cardMatch != .mismatch && !discountBusy && serverDiscount != .unknown
    }

    private func loadDiscounts() {
        guard let tx = transaction, discountsState != .loading else { return }
        let gen = loadGeneration
        discountsState = .loading
        Task { [weak self] in
            guard let self else { return }
            do {
                let list = try await client.fetchDiscounts(request: request, transaction: tx)
                guard !closed, gen == loadGeneration else { return }
                discounts = list
                discountsState = .ready
            } catch {
                guard !closed, gen == loadGeneration else { return }
                discountsState = .error
            }
        }
    }

    /// "Try again" on the discounts that did not load.
    public func retryDiscounts() { loadDiscounts() }

    /// "Card discounts available", on the payment options or the card form.
    public func openDiscounts() {
        guard discountsOffered, !discountBusy else { return }
        discountProblem = nil
        go(.discounts)
        if discountsState == .error { loadDiscounts() }
    }

    /// Applies `discount` and opens the card form with the new total. A
    /// transaction holds one discount, so the current one is reset first.
    public func chooseDiscount(_ discount: CardDiscount) async {
        guard let tx = transaction, !discountBusy, step == .discounts else { return }
        if isApplied(discount) {
            discountProblem = nil
            go(.card)
            return
        }
        applyingDiscountId = discount.discountId
        discountProblem = nil
        guard await reset() else {
            applyingDiscountId = nil
            return
        }
        do {
            let result = try await client.applyDiscount(request: request, transaction: tx, discount: discount)
            guard !closed else { return }
            applied = result
            offer = discount
            serverDiscount = .applied
            applyingDiscountId = nil
            go(.card)
        } catch {
            guard !closed else { return }
            if !Self.rejected(error) {
                // No clear answer: it may have been applied. Make sure it is not.
                serverDiscount = .unknown
                _ = await reset()
                guard !closed else { return }
            }
            applyingDiscountId = nil
            discountProblem = .notApplied
        }
    }

    /// "Remove" on the card form. Only the discount goes; the typed card stays.
    public func removeDiscount() async { await withoutDiscount { _ in } }

    /// "Pay without a discount" on the discounts step.
    public func payWithoutDiscount() async { await withoutDiscount { $0.go(.card) } }

    /// Runs `next` once the backend holds no discount. When the reset fails the
    /// customer stays where the problem can be shown.
    private func withoutDiscount(_ next: @MainActor (PaymentController) -> Void) async {
        if discountBusy { return }
        discountProblem = nil
        if serverDiscount != .none {
            let gen = generation
            let from = step
            let ok = await reset()
            guard !closed, gen == generation, from == step else { return }
            if !ok {
                if step != .card && step != .discounts { go(.discounts) }
                return
            }
        }
        next(self)
    }

    /// Makes sure the backend holds no discount. Returns false, with
    /// ``discountProblem`` set, when that could not be confirmed.
    private func reset() async -> Bool {
        guard serverDiscount != .none, let tx = transaction else { return true }
        resettingDiscount = true
        var cleared = false
        do {
            resetTotalMinor = try await client.resetDiscount(request: request, transaction: tx)
            cleared = true
        } catch {
            // After an unclear call, a clear refusal means there was nothing to
            // remove. Any other unclear answer leaves the total unknown.
            if Self.rejected(error) {
                cleared = serverDiscount == .unknown
            } else {
                serverDiscount = .unknown
            }
        }
        resettingDiscount = false
        if cleared {
            serverDiscount = .none
            applied = nil
            offer = nil
        } else {
            discountProblem = .notRemoved
        }
        return cleared && !closed
    }

    /// Whether the backend answered clearly that it did not do what was asked,
    /// as opposed to a lost, failed or unreadable answer.
    static func rejected(_ error: Error) -> Bool {
        guard let e = error as? OnepayAPIError, let status = e.httpStatus else { return false }
        return status < 500 && (e.kind == .configuration || e.kind == .server)
    }

    public func pickWallet(_ w: WalletProvider) {
        guard methods.wallets.contains(w) else { return }
        wallet = w
        walletProblem = nil
        go(.wallet)
    }

    /// Takes a card charge on from the service's answer: the bank's 3-D Secure
    /// page, the result poll, or the outcome.
    private func continueCharge(_ gen: Int, _ tx: CheckoutTransaction, _ result: CardChargeResult) async {
        switch result {
        case let .challengeRequired(page):
            challenge = page
            go(.hosted)
            watchHosted(gen)
        case .pending:
            // Accepted; keep the processing screen up while the result is fetched.
            let paidWith = self.paidWith
            await settle(gen, retry: hostedBack) { [client, request] in
                try await client.awaitPaymentResult(request: request, transaction: tx, paidWith: paidWith)
            }
        case let .finished(outcome):
            apply(outcome, retry: hostedBack)
        }
    }

    // MARK: Card

    public func submitCard() async {
        guard canPayCard, let tx = transaction else { return }
        let digits = digitsOnly(cardNumber)
        let exp = digitsOnly(expiry)
        let name = holderName.trimmingCharacters(in: .whitespaces)
        let details = CardDetails(
            number: digits,
            expiryMonth: Int(exp.prefix(2)) ?? 0,
            expiryYear: 2000 + (Int(exp.suffix(2)) ?? 0),
            cvv: cvv,
            holderName: name.isEmpty ? nil : name
        )
        let route = CardRoute.forNumber(digits)
        guard let providerId = methods.providerId(for: route.gatewayType) else {
            if methods.splitCard {
                // A Visa or Mastercard on the Amex form; its own row takes it.
                fail(
                    title: "Use the Visa or Mastercard option",
                    message: "Visa and Mastercard are paid on a separate page. Choose \"Visa or Mastercard\" in the "
                        + "payment options. No money was taken.",
                    code: "card_not_accepted", recoverable: true
                )
            } else {
                // The merchant has no gateway for this card; say so before sending it.
                fail(
                    title: "Card not accepted",
                    message: route.gatewayType == "MASTERCARD"
                        ? "This merchant does not accept Visa or Mastercard here. Try another card or a wallet."
                        : "This merchant accepts only Visa and Mastercard. Try another card or a wallet.",
                    code: "card_not_accepted", retry: .card
                )
            }
            return
        }
        paidWith = cardLabel
        processingWith = "your bank"
        hostedBack = .card
        generation += 1
        let gen = generation
        go(.processing)
        startSlowTimer(gen)
        do {
            let result = try await client.chargeCard(
                request: request, transaction: tx, providerId: providerId, card: details, saveCard: saveCard
            )
            guard !closed, gen == generation else { return }
            await continueCharge(gen, tx, result)
        } catch {
            guard !closed, gen == generation else { return }
            failAPI(error, retry: .card)
        }
    }

    /// Where a failure on or after the hosted page leads: the card form after
    /// the bank's 3-D Secure page for a typed card, the payment options after
    /// the provider's card page.
    private var hostedBack: PaymentStep = .card

    private func startHostedCard() {
        guard let tx = transaction else { return }
        paidWith = "Card"
        processingWith = "your card provider"
        hostedBack = .methods
        generation += 1
        let gen = generation
        go(.processing)
        openingCardPage = true
        startSlowTimer(gen)
        Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await client.requestHostedCardPage(request: request, transaction: tx)
                guard !closed, gen == generation else { return }
                challenge = page
                go(.hosted)
                watchHosted(gen)
            } catch {
                guard !closed, gen == generation else { return }
                failAPI(error)
            }
        }
    }

    /// How often the result is checked while the provider's page is open.
    public static let hostedWatchInterval: TimeInterval = 3

    /// The failure was "the merchant has no card gateway": the sheet stays
    /// open and offers the other payment options.
    public var merchantUnavailable: Bool { failureCode == Declined.merchantUnavailableCode }

    /// The button under a recoverable failure.
    public var retryLabel: String { retryStep == .methods ? "Try another payment option" : "Try again" }

    /// A second button to pick another payment option.
    public var offersOtherMethods: Bool { recoverableFailure && retryStep != .methods }

    /// After an unconfirmed payment the sheet must not offer another attempt:
    /// the first one may still complete.
    public var canRetry: Bool { failureCode != PaymentFailure.unconfirmedCode }

    /// Whether the failed screen returns to the merchant by itself.
    public var failureAutoCloses: Bool {
        settings.failureAutoCloseDelay != nil && canRetry && !recoverableFailure
    }

    /// While the provider's page is open, asks the backend for the result
    /// every few seconds. The page's return redirect is only a hint; this is
    /// the source of truth.
    private func watchHosted(_ gen: Int) {
        guard let tx = transaction else { return }
        let clock = self.clock
        watchTask = Task { [weak self] in
            while true {
                do { try await clock.sleep(seconds: Self.hostedWatchInterval) } catch { return }
                guard let self, !closed, gen == generation, step == .hosted else { return }
                if let outcome = try? await client.checkPaymentResult(request: request, transaction: tx, paidWith: paidWith),
                   !closed, gen == generation, step == .hosted {
                    generation += 1
                    challenge = nil
                    apply(outcome, retry: hostedBack)
                    return
                }
                // A failed check is not a failed payment; ask again.
                guard !closed, gen == generation, step == .hosted else { return }
            }
        }
    }

    private func startSlowTimer(_ gen: Int) {
        slowTask = after(Self.slowRequestHint) { c in
            guard gen == c.generation else { return }
            c.processingSlow = true
        }
    }

    /// Ends the step with a failure card that fits what went wrong. Every
    /// message says no money was taken: these calls fail before any charge.
    private func failAPI(_ error: Error, retry: PaymentStep = .methods) {
        switch (error as? OnepayAPIError)?.kind {
        case .timeout?:
            fail(title: "Request timed out",
                 message: "The payment service did not respond in time. No money was taken. Please try again.",
                 code: "timeout", retry: retry, recoverable: true)
        case .network?:
            fail(title: "No connection",
                 message: "Check your internet connection and try again. No money was taken.",
                 code: "network_error", retry: retry, recoverable: true)
        case .unauthorized?, .configuration?:
            // Another try cannot fix the merchant's setup.
            fail(title: "Card payments unavailable",
                 message: "This payment cannot be started right now. Please contact the merchant. No money was taken.",
                 code: "configuration", retry: .methods, recoverable: true)
        default:
            fail(title: "Something went wrong",
                 message: "We could not start this payment. No money was taken. Please try again.",
                 code: "server_error", retry: retry, recoverable: true)
        }
    }

    /// "Cancel" while the card page is still being requested.
    public func cancelOpening() {
        guard canCancelProcessing else { return }
        generation += 1
        go(.methods)
    }

    /// The hosted page could not be loaded in the web view.
    public func hostedPageFailed() {
        guard step == .hosted else { return }
        generation += 1
        challenge = nil
        fail(title: "Card page did not load", message: "We could not load the page. No money was taken.",
             code: "load_failed", retry: hostedBack)
    }

    /// Called by the hosted page when it reaches the return URL.
    public func onHostedReturn(_ returned: URL) async {
        guard let current = challenge, let tx = transaction, step == .hosted else { return }
        processingWith = "your bank"
        generation += 1
        let gen = generation
        go(.processing)
        let paidWith = self.paidWith
        await settle(gen, retry: hostedBack) { [client, request] in
            try await client.completeHostedChallenge(
                request: request, transaction: tx, challenge: current, returnedURL: returned, paidWith: paidWith
            )
        }
    }

    public func cancelHosted() {
        generation += 1
        challenge = nil
        go(hostedBack)
    }

    // MARK: Wallets

    /// How long past the approval time the result may still take to arrive.
    public static let walletResultGrace: TimeInterval = 30

    /// True while the approval request is being sent.
    @Published public private(set) var walletSending = false
    /// Why the last approval request was not sent; shown on the phone screen.
    @Published public private(set) var walletProblem: (title: String, message: String)? = nil

    /// The number without `+94` or a leading zero, e.g. `771234567`.
    private var phoneNational: String { digitsOnly(formatPhone(phone)) }

    public func sendWalletRequest() async {
        guard let tx = transaction, phoneComplete, !walletSending, step == .wallet else { return }
        generation += 1
        let gen = generation
        let wallet = self.wallet
        paidWith = "\(wallet.name) wallet"
        processingWith = wallet.name
        walletSending = true
        walletProblem = nil
        let sent: WalletRequestResult
        do {
            sent = try await client.requestWalletPayment(
                request: request, transaction: tx, wallet: wallet, phoneNational: phoneNational
            )
        } catch {
            sent = WalletMessages.forError(error, wallet)
        }
        guard !closed, gen == generation else { return }
        walletSending = false
        if case let .rejected(title, message) = sent {
            walletProblem = (title, message)
            return
        }
        go(.walletWait)
        startCountdown(gen)
        let outcome: PaymentOutcome
        do {
            outcome = try await client.awaitWalletApproval(
                request: request, transaction: tx, wallet: wallet, paidWith: paidWith,
                timeout: settings.walletApprovalTimeout
            )
        } catch {
            // The request is in the wallet app, so a lost answer is not a failure.
            outcome = .unconfirmed
        }
        guard !closed, gen == generation else { return }
        finishWallet(outcome)
    }

    /// Counts down by the clock, not by ticks: the customer approves in
    /// another app, where this one may be suspended.
    private func startCountdown(_ gen: Int) {
        let deadline = clock.now.addingTimeInterval(settings.walletApprovalTimeout)
        countdownSeconds = Int(settings.walletApprovalTimeout)
        let clock = self.clock
        countdownTask = Task { [weak self] in
            while true {
                do { try await clock.sleep(seconds: 1) } catch { return }
                guard let self, !Task.isCancelled else { return }
                let left = deadline.timeIntervalSince(clock.now)
                countdownSeconds = left < 0 ? 0 : Int(left.rounded(.up))
                if countdownSeconds > 0 { continue }
                // The client makes its last check now. Do not wait for it forever.
                do { try await clock.sleep(seconds: Self.walletResultGrace) } catch { return }
                guard !closed, gen == generation else { return }
                generation += 1
                finishWallet(.unconfirmed)
                return
            }
        }
    }

    private func finishWallet(_ outcome: PaymentOutcome) {
        guard outcome == .unconfirmed else {
            apply(outcome, retry: .wallet)
            return
        }
        fail(title: WalletMessages.unconfirmedTitle(wallet), message: WalletMessages.unconfirmedMessage(wallet),
             code: PaymentFailure.unconfirmedCode, retry: .wallet)
    }

    /// "Open {wallet}" on the waiting screen.
    public var walletAppLink: URL? { wallet.appLink }

    // MARK: Outcomes

    private func settle(_ gen: Int, retry: PaymentStep, _ run: @escaping @Sendable () async throws -> PaymentOutcome) async {
        do {
            let outcome = try await run()
            guard !closed, gen == generation else { return }
            apply(outcome, retry: retry)
        } catch {
            guard !closed, gen == generation, !(error is CancellationError) else { return }
            fail(title: "Something went wrong",
                 message: "We could not confirm this payment. If money left your account it will be returned automatically.",
                 code: "network_error", retry: retry)
        }
    }

    private func apply(_ outcome: PaymentOutcome, retry: PaymentStep) {
        switch outcome {
        case let .paid(r):
            // The receipt with the total the backend confirmed with the discount.
            receipt = hasDiscount ? r.with(discountMinor: savedMinor, amountMinor: payableMinor) : r
            go(.success)
            if let delay = settings.successAutoCloseDelay {
                autoCloseTask = after(delay) { $0.close() }
            }
        case let .declined(d):
            // Another card cannot help when the merchant has no card gateway.
            let unavailable = d.code == Declined.merchantUnavailableCode
            fail(title: d.title, message: d.message, code: d.code,
                 retry: unavailable ? .methods : retry,
                 recoverable: unavailable || d.code == Declined.gatewayErrorCode)
        case .unconfirmed:
            fail(title: "We are still confirming your payment",
                 message: "We have not heard back yet. Please do not pay again. If the payment went through, the merchant "
                     + "will be told; if not, any money taken is returned automatically.",
                 code: PaymentFailure.unconfirmedCode, retry: retry)
        }
    }

    private func fail(title: String, message: String, code: String?, retry: PaymentStep = .methods, recoverable: Bool = false) {
        recoverableFailure = recoverable
        failedAt = clock.now
        failureTitle = title
        failureMessage = message
        failureCode = code
        retryStep = retry
        go(.failed)
        if failureAutoCloses, let delay = settings.failureAutoCloseDelay {
            autoCloseTask = after(delay) { $0.close() }
        }
    }

    /// "Try another card" / "Try again": returns to where the failure came from.
    public func retry() async {
        if discountBusy { return }
        clearSecrets()
        if retryStep == .methods { return await goToMethods() }
        generation += 1
        go(retryStep)
    }

    // MARK: Closing

    /// Resolves the result with the outcome that matches the current step.
    public func close() {
        guard !closed else { return }
        generation += 1
        loadGeneration += 1
        cancelTimers()
        sessionTask?.cancel()
        sessionTask = nil
        loadTask?.cancel()
        let value: PaymentResult
        switch step {
        case .success where receipt != nil: value = .success(receipt!)
        case .failed: value = .failure(PaymentFailure(title: failureTitle, message: failureMessage, code: failureCode))
        default: value = .cancelled
        }
        clearSecrets()
        complete(value)
    }

    private func clearSecrets() {
        cardNumber = ""
        expiry = ""
        cvv = ""
        holderName = ""
    }
}
