@testable import OnepayCore
import XCTest

@MainActor
final class PaymentControllerTests: XCTestCase {
    private var clock: TestClock!

    override func setUp() async throws {
        clock = TestClock()
    }

    private func fake(
        providerKeys: [String] = FakeOnepayClient.defaultProviderKeys,
        cardDiscounts: Bool = false,
        sessionLifetime: TimeInterval? = nil
    ) -> FakeOnepayClient {
        FakeOnepayClient(
            processingDelay: 0, walletApprovalDelay: 0, networkDelay: 0, providerKeys: providerKeys,
            cardDiscounts: cardDiscounts, sessionLifetime: sessionLifetime, clock: clock
        )
    }

    private func loaded(_ client: OnepayClient, settings: PaymentSettings = PaymentSettings(
        successAutoCloseDelay: nil, failureAutoCloseDelay: nil
    )) async -> PaymentController {
        let c = PaymentController(request: sampleRequest, client: client, settings: settings, clock: clock)
        c.start()
        await clock.settle()
        return c
    }

    private func typeValidCard(_ c: PaymentController, number: String = "4242 4242 4242 4242") {
        c.cardNumber = number
        c.expiry = "12 / 39"
        c.cvv = "123"
        c.holderName = "John Doe"
    }

    func testLoadsTheMethodsTheBackendEnabled() async {
        let c = await loaded(fake())
        XCTAssertEqual(c.loadState, .ready)
        XCTAssertEqual(c.methods.cardFlow, .own)
        XCTAssertEqual(c.methods.wallets.map(\.id), ["frimi", "qplus", "helapay"])
        XCTAssertTrue(c.canClose)
    }

    func testALoadErrorCanBeRetried() async {
        let client = fake()
        client.failLoad = true
        let c = await loaded(client)
        XCTAssertEqual(c.loadState, .error)
        XCTAssertEqual(c.loadError?.kind, .network)
        client.failLoad = false
        c.retryLoad()
        await clock.settle()
        XCTAssertEqual(c.loadState, .ready)
    }

    func testClosingOnTheMethodsIsACancel() async {
        let c = await loaded(fake())
        c.close()
        let result = await c.waitForResult()
        XCTAssertEqual(result, .cancelled)
    }

    func testCardThroughTheBankPageToSuccess() async {
        let c = await loaded(fake())
        c.openCard()
        XCTAssertEqual(c.step, .card)
        XCTAssertFalse(c.canPayCard)
        typeValidCard(c)
        XCTAssertTrue(c.canPayCard)
        XCTAssertEqual(c.cardLabel, "VISA ending 4242")
        await c.submitCard()
        XCTAssertEqual(c.step, .hosted)
        XCTAssertNotNil(c.challenge?.html)
        await c.onHostedReturn(URL(string: "onepay-fake://return?status=approved")!)
        XCTAssertEqual(c.step, .success)
        XCTAssertEqual(c.receipt?.paidWith, "VISA ending 4242")
        c.close()
        let result = await c.waitForResult()
        XCTAssertEqual(result.reference, "OP-7K2M-91D")
        XCTAssertEqual(c.cardNumber, "", "Card data is cleared when the sheet closes")
        XCTAssertEqual(c.cvv, "")
    }

    func testCancellingOnTheBankPageIsAFinalFailure() async {
        let c = await loaded(fake())
        c.openCard()
        typeValidCard(c)
        await c.submitCard()
        await c.onHostedReturn(URL(string: "onepay-fake://return?status=cancelled")!)
        XCTAssertEqual(c.step, .failed)
        XCTAssertEqual(c.failureCode, "cancelled")
        XCTAssertFalse(c.recoverableFailure)
        c.close()
        let result = await c.waitForResult()
        XCTAssertEqual(result, .failure(PaymentFailure(title: "Payment not approved",
                                                       message: "You cancelled on your bank’s page. No money was taken.",
                                                       code: "cancelled")))
    }

    func testTheHostedPageIsWatchedEveryFewSeconds() async {
        let client = fake()
        client.statusChecks = [nil, .declined(Declined(title: "No", message: "No", code: "failed"))]
        let c = await loaded(client)
        c.openCard()
        typeValidCard(c)
        await c.submitCard()
        XCTAssertEqual(c.step, .hosted)
        await clock.advance(by: 3)
        XCTAssertEqual(c.step, .hosted, "Pending keeps the page open")
        await clock.advance(by: 3)
        XCTAssertEqual(c.step, .failed)
        XCTAssertEqual(c.retryStep, .card)
    }

    func testACardTheMerchantCannotTakeIsRefusedBeforeSending() async {
        let c = await loaded(fake(providerKeys: ["MASTERCARD"]))
        c.openCard()
        typeValidCard(c, number: "3782 822463 10005")
        c.cvv = "1234"
        await c.submitCard()
        XCTAssertEqual(c.step, .failed)
        XCTAssertEqual(c.failureCode, "card_not_accepted")
        XCTAssertEqual(c.failureMessage, "This merchant accepts only Visa and Mastercard. Try another card or a wallet.")
        await c.retry()
        XCTAssertEqual(c.step, .card)
    }

    func testTheHostedCardPageCanBeCancelledWhenSlow() async {
        let client = FakeOnepayClient(networkDelay: 0, hostedPageDelay: 30, providerKeys: ["PAYCORP"], clock: clock)
        let c = await loaded(client)
        XCTAssertEqual(c.methods.cardFlow, .hosted)
        c.openCard()
        await clock.settle()
        XCTAssertEqual(c.step, .processing)
        XCTAssertEqual(c.processingTitle, "Opening the secure card page")
        XCTAssertFalse(c.processingSlow)
        await clock.advance(by: 8)
        XCTAssertTrue(c.processingSlow)
        XCTAssertTrue(c.canCancelProcessing)
        c.cancelOpening()
        XCTAssertEqual(c.step, .methods)
        await clock.advance(by: 30)
        XCTAssertEqual(c.step, .methods, "A late page is ignored")
    }

    func testAPageRequestErrorIsRecoverable() async {
        let client = fake(providerKeys: ["PAYCORP"])
        client.hostedPageError = OnepayAPIError(.network, "offline")
        let c = await loaded(client)
        c.openCard()
        await clock.settle()
        XCTAssertEqual(c.step, .failed)
        XCTAssertTrue(c.recoverableFailure)
        XCTAssertEqual(c.failureCode, "network_error")
        XCTAssertEqual(c.retryLabel, "Try another payment option")
    }

    // MARK: Wallets

    func testWalletApproval() async {
        let c = await loaded(fake())
        c.pickWallet(.qplus)
        XCTAssertEqual(c.step, .wallet)
        c.phone = "77 123 456"
        XCTAssertFalse(c.phoneComplete)
        c.phone = "77 123 4567"
        XCTAssertTrue(c.phoneComplete)
        await c.sendWalletRequest()
        XCTAssertEqual(c.step, .success)
        XCTAssertEqual(c.receipt?.paidWith, "Qplus wallet")
    }

    func testAWalletRejectionStaysOnThePhoneScreen() async {
        let client = fake()
        client.walletRequestResult = WalletMessages.notRegistered(.qplus)
        let c = await loaded(client)
        c.pickWallet(.qplus)
        c.phone = "771234567"
        await c.sendWalletRequest()
        XCTAssertEqual(c.step, .wallet)
        XCTAssertEqual(c.walletProblem?.title, "Number not active on Qplus")
        c.phone = "771234568"
        XCTAssertNil(c.walletProblem, "Editing the number clears the problem")
    }

    func testNoWalletAnswerIsUnconfirmedAndCannotBeRetried() async {
        let client = FakeOnepayClient(walletApprovalDelay: 999, networkDelay: 0, clock: clock)
        let c = await loaded(client, settings: PaymentSettings(walletApprovalTimeout: 120, successAutoCloseDelay: nil, failureAutoCloseDelay: 6))
        c.pickWallet(.frimi)
        c.phone = "771234567"
        let sending = Task { await c.sendWalletRequest() }
        await clock.settle()
        XCTAssertEqual(c.step, .walletWait)
        XCTAssertEqual(c.countdownSeconds, 120)
        await clock.advance(by: 60)
        XCTAssertEqual(c.countdownSeconds, 60)
        await clock.advance(by: 61)
        await sending.value
        XCTAssertEqual(c.step, .failed)
        XCTAssertEqual(c.failureCode, PaymentFailure.unconfirmedCode)
        XCTAssertEqual(c.failureTitle, "No answer from FriMi yet")
        XCTAssertFalse(c.canRetry)
        XCTAssertFalse(c.failureAutoCloses, "An unconfirmed payment stays on screen")
    }

    // MARK: Session

    func testTheSessionWarnsThenEndsTheSheet() async {
        let c = await loaded(fake(sessionLifetime: 120))
        XCTAssertFalse(c.sessionEndingSoon)
        // Treated as over 15 s early: warning from 105 - 60 = 45 s.
        await clock.advance(by: 46)
        XCTAssertTrue(c.sessionEndingSoon)
        XCTAssertEqual(c.sessionSecondsLeft, 59)
        await clock.advance(by: 60)
        let result = await c.waitForResult()
        guard case let .failure(failure) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(failure.code, PaymentFailure.sessionExpiredCode)
    }

    func testAPaymentUnderWayIsNotCutOff() async {
        let c = await loaded(fake(sessionLifetime: 120))
        c.openCard()
        typeValidCard(c)
        await c.submitCard()
        XCTAssertEqual(c.step, .hosted)
        await clock.advance(by: 106)
        XCTAssertTrue(c.sessionEnded)
        XCTAssertNil(c.result, "The bank page stays open")
        await c.onHostedReturn(URL(string: "onepay-fake://return?status=cancelled")!)
        XCTAssertEqual(c.step, .failed)
        XCTAssertNil(c.result, "The outcome is shown")
        await c.retry()
        let result = await c.waitForResult()
        guard case let .failure(failure) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(failure.code, PaymentFailure.sessionExpiredCode, "Starting another payment ends the session")
    }

    // MARK: Discounts

    func testDiscountAppliedThenRemovedBeforeAWallet() async {
        let client = fake(cardDiscounts: true)
        let c = await loaded(client)
        XCTAssertTrue(c.discountsOffered)
        XCTAssertEqual(c.topDiscountPercent, "15")
        c.openDiscounts()
        XCTAssertEqual(c.step, .discounts)
        let offer = c.discounts[0]
        await c.chooseDiscount(offer)
        XCTAssertEqual(c.step, .card)
        XCTAssertTrue(c.isApplied(offer))
        XCTAssertEqual(c.payableMinor, 8500)
        XCTAssertEqual(c.savedMinor, 1500)
        typeValidCard(c, number: "5555 5555 5555 4444")
        XCTAssertEqual(c.cardMatch, .mismatch)
        XCTAssertFalse(c.canPayCard, "A card outside the offer cannot pay the lower price")
        typeValidCard(c)
        XCTAssertEqual(c.cardMatch, .matches)
        XCTAssertTrue(c.canPayCard)
        await c.back()
        XCTAssertEqual(c.step, .discounts, "Back from the card form goes to the offers")
        await c.goToMethods()
        XCTAssertEqual(c.step, .methods)
        XCTAssertFalse(c.hasDiscount)
        XCTAssertEqual(c.payableMinor, 10000)
        XCTAssertEqual(client.discountCalls, ["list", "apply sample", "reset"])
    }

    func testAnUnclearApplyBlocksPayingUntilAResetConfirmsTheTotal() async {
        let client = fake(cardDiscounts: true)
        let c = await loaded(client)
        c.openDiscounts()
        client.applyDiscountError = OnepayAPIError(.timeout, "slow")
        client.resetDiscountError = OnepayAPIError(.network, "offline")
        await c.chooseDiscount(c.discounts[0])
        XCTAssertEqual(c.step, .discounts)
        XCTAssertEqual(c.discountProblem, .notApplied)
        XCTAssertEqual(client.discountCalls, ["list", "apply sample", "reset"])
        // The total is not known: paying stays blocked.
        await c.payWithoutDiscount()
        XCTAssertEqual(c.step, .discounts)
        XCTAssertEqual(c.discountProblem, .notRemoved)
        client.resetDiscountError = nil
        await c.payWithoutDiscount()
        XCTAssertEqual(c.step, .card)
        typeValidCard(c)
        XCTAssertTrue(c.canPayCard)
    }

    func testAClearRefusalNeedsNoReset() async {
        let client = fake(cardDiscounts: true)
        let c = await loaded(client)
        c.openDiscounts()
        client.applyDiscountError = OnepayAPIError(.configuration, "no", httpStatus: 400)
        await c.chooseDiscount(c.discounts[0])
        XCTAssertEqual(c.discountProblem, .notApplied)
        XCTAssertEqual(client.discountCalls, ["list", "apply sample"])
    }

    func testHostedCheckoutsAreNeverOfferedDiscounts() async {
        let c = await loaded(fake(providerKeys: ["PAYCORP", "NTB-AMEX"], cardDiscounts: true))
        XCTAssertTrue(c.methods.splitCard)
        XCTAssertFalse(c.discountsOffered)
    }

    func testSuccessClosesByItself() async {
        let c = await loaded(fake(), settings: PaymentSettings(successAutoCloseDelay: 4))
        c.pickWallet(.qplus)
        c.phone = "771234567"
        await c.sendWalletRequest()
        XCTAssertEqual(c.step, .success)
        await clock.advance(by: 4)
        let result = await c.waitForResult()
        guard case .success = result else { return XCTFail("\(result)") }
    }
}
