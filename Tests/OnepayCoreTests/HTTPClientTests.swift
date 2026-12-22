@testable import OnepayCore
import XCTest

private let created = #"{"status":200,"message":"ok","data":{"ipg_transaction_id":"SN5H1","client_secret":"ocs_NEW","client_secret_expires_in":1800}}"#

private let verified = """
{"status":200,"message":"Transaction Verify Successfully","data":{
 "transaction_status":"KOKO_APPROVED","is_eligible_for_discount":true,
 "app":{"app_id":"A","app_token":"SECRET-TOKEN","hash_salt":"SECRET-SALT"},
 "provider_keys":[
  {"id":1,"key":"MASTERCARD","merchant_identifier":"LIVE-MPGS"},
  {"id":2,"key":"FRIMI"},
  {"id":4,"key":"Q-PLUS"},
  {"id":5,"key":"KOKOPAY"}]}}
"""

private func status(paid: Bool, _ text: String?) -> StubProtocol.Reply {
    let t = text.map { "\"\($0)\"" } ?? "null"
    return .json(200, #"{"status":200,"data":{"status":\#(paid),"ipg_transaction_id":"SN5H1","amount":100,"currency":"LKR","transaction_status":\#(t)}}"#)
}

final class CheckoutTests: XCTestCase {
    func testPostsTheBodyWithTheHashLast() async throws {
        StubProtocol.reset { _ in .json(200, created) }
        let tx = try await httpClient().startTransaction(request: sampleRequest)
        XCTAssertEqual(tx.ipgTransactionId, "SN5H1")
        XCTAssertEqual(tx.clientSecret, "ocs_NEW")
        XCTAssertEqual(tx.sessionLifetime, 1800)
        let sent = try XCTUnwrap(StubProtocol.sent.first)
        XCTAssertEqual(sent.request.url?.absoluteString, "https://onepay-api-manager-uat.onepayapi.lk/v3/checkout/sdk/")
        XCTAssertEqual(sent.header("Authorization"), "TOKEN1")
        let body = String(decoding: sent.body, as: UTF8.self)
        XCTAssertTrue(body.hasPrefix(#"{"currency":"LKR","amount":100.0,"app_id":"APP1","reference":"OT-88213456""#), body)
        XCTAssertTrue(body.hasSuffix(#""sdk_identity":"\#(identityHash)","hash":"\#(checkoutHash)"}"#), body)
        XCTAssertFalse(body.contains(Bundle.main.bundleIdentifier ?? "\u{0}"), "The bundle id is never sent")
    }

    func testAnUnregisteredIdentityIsAConfigurationError() async {
        StubProtocol.reset { _ in .json(403, #"{"status":403,"message":"forbidden"}"#) }
        do {
            _ = try await httpClient().startTransaction(request: sampleRequest)
            XCTFail("Expected an error")
        } catch let e as OnepayAPIError {
            XCTAssertEqual(e.kind, .configuration)
            XCTAssertEqual(e.httpStatus, 403)
            XCTAssertTrue(e.message.contains("did not accept this app's identity"))
        } catch { XCTFail("\(error)") }
    }

    func testInvalidRequestsNeverReachTheNetwork() async {
        StubProtocol.reset { _ in .json(200, created) }
        var bad = sampleRequest
        bad.orderId = "short"
        let k1 = await kindOf { try await httpClient().startTransaction(request: bad) }
        XCTAssertEqual(k1, .configuration)
        var noHash = sampleRequest
        noHash.checkoutHash = nil
        let k2 = await kindOf { try await httpClient().startTransaction(request: noHash) }
        XCTAssertEqual(k2, .configuration)
        let wrongIdentity = OnepayHTTPClient(environment: .sandbox, appId: "A", appToken: "T", identityHash: "ABC",
                                             session: StubProtocol.session())
        let k3 = await kindOf { try await wrongIdentity.startTransaction(request: sampleRequest) }
        XCTAssertEqual(k3, .configuration)
        XCTAssertTrue(StubProtocol.sent.isEmpty)
    }

    func testAResponseWithoutAClientSecretIsInvalid() async {
        StubProtocol.reset { _ in .json(200, #"{"status":200,"data":{"ipg_transaction_id":"X"}}"#) }
        let kind = await kindOf { try await httpClient().startTransaction(request: sampleRequest) }
        XCTAssertEqual(kind, .invalid)
    }

    func testFailuresMapToTypedErrors() async {
        let cases: [(StubProtocol.Reply, OnepayAPIError.Kind)] = [
            (.json(401, "{}"), .unauthorized),
            (.json(500, "{}"), .server),
            (.json(504, "{}"), .timeout),
            (.json(408, "{}"), .timeout),
            (.json(400, #"{"message":"Invalid request body","error":"orderId: too short"}"#), .configuration),
            (.json(200, #"{"status":400,"message":"bad"}"#), .configuration),
            (.json(200, #"{"status":500,"message":"bad"}"#), .server),
            (.raw(200, Data("<html>".utf8)), .invalid),
            (.error(.notConnectedToInternet), .network),
            (.error(.timedOut), .timeout),
        ]
        for (reply, expected) in cases {
            StubProtocol.reset { _ in reply }
            let kind = await kindOf { try await httpClient().startTransaction(request: sampleRequest) }
            XCTAssertEqual(kind, expected, "\(reply)")
        }
    }

    func testA400KeepsTheAPIReasonForTheDeveloper() async {
        StubProtocol.reset { _ in .json(400, #"{"message":"Invalid request body","error":"orderId: too short"}"#) }
        do {
            _ = try await httpClient().startTransaction(request: sampleRequest)
        } catch let e as OnepayAPIError {
            XCTAssertEqual(e.message, "Invalid request body: orderId: too short")
        } catch { XCTFail("\(error)") }
    }

    func testVerifiesWithTheClientSecret() async throws {
        StubProtocol.reset { _ in .json(200, verified) }
        let options = try await httpClient().fetchPaymentOptions(transaction: sampleTransaction)
        XCTAssertEqual(options.providerKeys.map(\.key), ["MASTERCARD", "FRIMI", "Q-PLUS", "KOKOPAY"])
        XCTAssertTrue(options.eligibleForDiscount)
        let sent = try XCTUnwrap(StubProtocol.sent.first)
        XCTAssertEqual(sent.path, "/v3/gateway/sdk/verify/")
        XCTAssertEqual(sent.header("Authorization"), "Bearer ocs_TEST")
        XCTAssertEqual(sent.header("X-Onepay-Sdk-Identifier"), identityHash)
        XCTAssertEqual(sent.json?["onepay_transaction_id"], "SN5H1")
    }

    func testAVerifyResponseWithoutProviderKeysIsInvalid() async {
        StubProtocol.reset { _ in .json(200, #"{"status":200,"data":{}}"#) }
        let kind = await kindOf { try await httpClient().fetchPaymentOptions(transaction: sampleTransaction) }
        XCTAssertEqual(kind, .invalid)
    }

    func testProductionUsesTheLiveHosts() {
        XCTAssertEqual(OnepayEnvironment.production.checkoutURL("/checkout/sdk/").host, "api.onepay.lk")
        XCTAssertEqual(OnepayEnvironment.production.sdkURL("/card/charge/").absoluteString,
                       "https://plugin-be-v2.onepay.lk/api/v1/sdk/card/charge/")
        XCTAssertFalse(OnepayEnvironment.sandbox.frimiAvailable)
    }

    func testLogsMaskSecretsAndContactDetails() {
        let body: JSON = ["hash": "H", "sdk_identity": "I", "customer_email": "a@b.c", "card": "C", "amount": 1,
                          "nested": ["client_secret": "S"]]
        let masked = OnepayHTTPClient.maskBody(body)
        for secret in ["\"H\"", "\"I\"", "a@b.c", "\"C\"", "\"S\""] { XCTAssertFalse(masked.contains(secret), masked) }
        XCTAssertTrue(masked.contains("\"amount\":1"))
        let headers = OnepayHTTPClient.redactHeaders(["Authorization": "Bearer ocs_x", "X-Onepay-Sdk-Identifier": "id", "Accept": "json"])
        XCTAssertFalse(headers.contains("ocs_x"))
        XCTAssertFalse(headers.contains(": id"))
        XCTAssertTrue(headers.contains("Accept: json"))
    }
}

final class CardChargeTests: XCTestCase {
    private let card = CardDetails(number: "4242424242424242", expiryMonth: 12, expiryYear: 2039, cvv: "987", holderName: "John Doe")

    private func charge(_ reply: StubProtocol.Reply, card: CardDetails? = nil) async throws -> CardChargeResult {
        StubProtocol.reset { _ in reply }
        return try await httpClient().chargeCard(
            request: sampleRequest, transaction: sampleTransaction, providerId: 7, card: card ?? self.card, saveCard: false
        )
    }

    func testPostsTheEncryptedCardToTheSDKService() async throws {
        _ = try await charge(.json(200, #"{"status":1000,"data":{}}"#))
        let sent = try XCTUnwrap(StubProtocol.sent.first)
        XCTAssertEqual(sent.request.url?.absoluteString,
                       "https://plugin-be-uat-hyf8d9evcebpfzfp.southeastasia-01.azurewebsites.net/api/v1/sdk/card/charge/")
        XCTAssertEqual(sent.header("Authorization"), "Bearer ocs_TEST")
        let json = try XCTUnwrap(sent.json)
        XCTAssertEqual(json["provider_id"], 7)
        XCTAssertEqual(json["gateway_type"], "MASTERCARD")
        XCTAssertEqual(json["card_type"], "MASTERCARD")
        XCTAssertEqual(json["card_brand"], "Visa")
        XCTAssertEqual(Data(base64Encoded: json["card"]?.stringValue ?? "")?.count, 256)
        XCTAssertEqual(json["device"]?["browserDetails"]?["timeZone"], 330)
        let body = String(decoding: sent.body, as: UTF8.self)
        XCTAssertFalse(body.contains("4242424242424242"))
        XCTAssertFalse(body.contains("987"))
    }

    func testOtherCardsGoToNTBAmex() async throws {
        let amex = CardDetails(number: "378282246310005", expiryMonth: 12, expiryYear: 2039, cvv: "1234", holderName: "J D")
        _ = try await charge(.json(200, #"{"status":1000,"data":{}}"#), card: amex)
        let json = try XCTUnwrap(StubProtocol.sent.first?.json)
        XCTAssertEqual(json["gateway_type"], "NTB-AMEX")
        XCTAssertEqual(json["card_type"], "NTB")
        XCTAssertEqual(json["card_brand"], "Amex")
    }

    func testThreeDSecureBuildsAFormThatPostsCreqToTheACS() async throws {
        let result = try await charge(.json(200, #"{"status":1000,"data":{"acs_url":"https://acs.bank.lk/3ds?a=1&b=\"2\"","acs_creq":"eyJ<x>"}}"#))
        guard case let .challengeRequired(ch) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(ch.displayHost, "acs.bank.lk")
        XCTAssertEqual(ch.returnURL, OnepayHTTPClient.redirectURL)
        let html = try XCTUnwrap(ch.html)
        XCTAssertTrue(html.contains(#"name="creq" value="eyJ&lt;x&gt;""#), html)
        XCTAssertFalse(html.contains("\"2\""), "The action is escaped")
    }

    func testAnInsecureACSIsRejected() async {
        let kind = await kindOf { try await self.charge(.json(200, #"{"status":1000,"data":{"acs_url":"http://acs","acs_creq":"x"}}"#)) }
        XCTAssertEqual(kind, .invalid)
    }

    func testCardServiceAnswers() async throws {
        let pending = try await charge(.json(200, #"{"status":1000,"data":{"redirect_url":"https://x"}}"#))
        XCTAssertEqual(pending, .pending)
        let empty = try await charge(.json(200, #"{"status":1000,"message":"Payment Done","data":{}}"#))
        XCTAssertEqual(empty, .pending)
        let other = try await charge(.json(200, #"{"status":1000,"data":{"error":"x"}}"#))
        XCTAssertEqual(other, .finished(.declined(OnepayHTTPClient.rejectedByBank)))
        let recheck = try await charge(.json(400, #"{"status":1003,"message":"card_payment_initiate_failed"}"#))
        XCTAssertEqual(recheck, .finished(.declined(OnepayHTTPClient.checkCardDetails)))
        let unsubscribed = try await charge(.json(200, #"{"status":1002,"message":"unsubscribed"}"#))
        XCTAssertEqual(unsubscribed, .finished(.declined(OnepayHTTPClient.merchantUnavailable)))
        let auth = try await charge(.json(200, #"{"status":1005,"message":"Authentication Failed","data":{"x":1}}"#))
        XCTAssertEqual(auth, .finished(.declined(OnepayHTTPClient.rejectedByBank)))
        let invalid = try await charge(.json(200, #"{"status":1001,"message":"invalid request"}"#))
        XCTAssertEqual(invalid, .finished(.declined(OnepayHTTPClient.gatewayError)))
        let httpError = try await charge(.json(500, "oops"))
        XCTAssertEqual(httpError, .finished(.declined(OnepayHTTPClient.gatewayError)))
    }

    func testNoAnswerStaysAnError() async {
        let timeout = await kindOf { try await self.charge(.json(504, "{}")) }
        XCTAssertEqual(timeout, .timeout)
        let offline = await kindOf { try await self.charge(.error(.notConnectedToInternet)) }
        XCTAssertEqual(offline, .network)
    }

    func testHostedPage() async throws {
        StubProtocol.reset { _ in .json(200, #"{"status":200,"responseData":{"paymentPageUrl":"https://pay.example/p","reqid":"R1"}}"#) }
        let page = try await httpClient().requestHostedCardPage(request: sampleRequest, transaction: sampleTransaction)
        XCTAssertEqual(page.url?.absoluteString, "https://pay.example/p")
        XCTAssertEqual(page.sessionId, "R1")
        XCTAssertEqual(StubProtocol.sent.first?.path, "/api/v1/sdk/card/hosted-page/")
        StubProtocol.reset { _ in .json(200, #"{"status":200,"responseData":{"paymentPageUrl":"http://pay.example/p"}}"#) }
        let kind = await kindOf { try await httpClient().requestHostedCardPage(request: sampleRequest, transaction: sampleTransaction) }
        XCTAssertEqual(kind, .invalid)
        XCTAssertGreaterThan(OnepayHTTPClient.hostedCardPageTimeout, 60)
    }
}

final class TransactionResultTests: XCTestCase {
    func testPostsAppIdAndTheTransactionIdWithTheAppToken() async throws {
        StubProtocol.reset { _ in status(paid: true, "SUCCESS") }
        let outcome = try await httpClient().checkPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA")
        guard case let .paid(receipt)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(receipt.amountMinor, 10000)
        let sent = try XCTUnwrap(StubProtocol.sent.first)
        XCTAssertEqual(sent.path, "/v3/transaction/status/")
        XCTAssertEqual(sent.header("Authorization"), "TOKEN1")
        XCTAssertEqual(sent.json?["app_id"], "APP1")
        XCTAssertEqual(sent.json?["onepay_transaction_id"], "SN5H1")
    }

    func testAwaitPollsUntilPaid() async throws {
        var calls = 0
        StubProtocol.reset { _ in
            calls += 1
            return calls < 3 ? status(paid: false, "PENDING") : status(paid: true, nil)
        }
        let clock = InstantClock()
        let outcome = try await httpClient(clock: clock).awaitPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA")
        guard case .paid = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(clock.sleeps, [2, 2])
    }

    func testAwaitReturnsAFailureAsSoonAsItIsFinal() async throws {
        StubProtocol.reset { _ in status(paid: false, "CARD FAILED") }
        let outcome = try await httpClient().awaitPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA")
        guard case let .declined(d) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(d.code, "failed")
        XCTAssertEqual(StubProtocol.sent.count, 1)
    }

    func testAwaitEndsUnconfirmedWhenItStaysPending() async throws {
        StubProtocol.reset { _ in status(paid: false, "PENDING") }
        let clock = InstantClock()
        let outcome = try await httpClient(clock: clock).awaitPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA")
        XCTAssertEqual(outcome, .unconfirmed)
        // 2 s for the first checks, then 5 s, up to 60 s.
        XCTAssertEqual(clock.sleeps.prefix(5), [2, 2, 2, 2, 5])
        XCTAssertGreaterThanOrEqual(clock.sleeps.reduce(0, +), 60)
    }

    func testAwaitRidesOutAFewServerErrorsButNotMany() async throws {
        var calls = 0
        StubProtocol.reset { _ in
            calls += 1
            return calls <= 3 ? .json(500, "{}") : status(paid: true, nil)
        }
        let outcome = try await httpClient().awaitPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA")
        guard case .paid = outcome else { return XCTFail("\(outcome)") }

        StubProtocol.reset { _ in .json(500, "{}") }
        let kind = await kindOf { try await httpClient().awaitPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA") }
        XCTAssertEqual(kind, .server)
        XCTAssertEqual(StubProtocol.sent.count, OnepayHTTPClient.maxStatusFailures)
    }

    func testAwaitDoesNotRetryARejectedToken() async {
        StubProtocol.reset { _ in .json(401, "{}") }
        let kind = await kindOf { try await httpClient().awaitPaymentResult(request: sampleRequest, transaction: sampleTransaction, paidWith: "VISA") }
        XCTAssertEqual(kind, .unauthorized)
        XCTAssertEqual(StubProtocol.sent.count, 1)
    }
}

final class WalletTests: XCTestCase {
    private func request(_ wallet: WalletProvider, phone: String = "771234567", environment: OnepayEnvironment = .production,
                         reply: StubProtocol.Reply) async throws -> WalletRequestResult {
        StubProtocol.reset { _ in reply }
        return try await httpClient(environment: environment).requestWalletPayment(
            request: sampleRequest, transaction: sampleTransaction, wallet: wallet, phoneNational: phone
        )
    }

    func testFriMiGetsTheEncryptedNumber() async throws {
        let result = try await request(.frimi, reply: .json(200, #"{"status":200}"#))
        XCTAssertEqual(result, .sent)
        let sent = try XCTUnwrap(StubProtocol.sent.first)
        XCTAssertEqual(sent.request.url?.absoluteString, "https://plugin-be-v2.onepay.lk/api/v1/sdk/wallet/frimi/")
        XCTAssertEqual(Data(base64Encoded: sent.json?["phone_number"]?.stringValue ?? "")?.count, 256)
    }

    func testFriMiIsNeverCalledFromTheSandbox() async throws {
        let result = try await request(.frimi, environment: .sandbox, reply: .json(200, #"{"status":200}"#))
        XCTAssertEqual(result, WalletMessages.notAvailable(.frimi))
        XCTAssertTrue(StubProtocol.sent.isEmpty)
    }

    func testQplusGetsThePlainTenDigitNumber() async throws {
        let result = try await request(.qplus, phone: "0771234567", reply: .json(201, #"{"status":201}"#))
        XCTAssertEqual(result, .sent)
        XCTAssertEqual(StubProtocol.sent.first?.json?["phone_number"], "0771234567")
        _ = try await request(.qplus, phone: "771234567", reply: .json(201, #"{"status":201}"#))
        XCTAssertEqual(StubProtocol.sent.first?.json?["phone_number"], "0771234567")
    }

    func testWalletErrors() async throws {
        let inactive = try await request(.frimi, reply: .json(200, #"{"status":400,"message":"Customer is inactive"}"#))
        XCTAssertEqual(inactive, WalletMessages.notRegistered(.frimi))
        let decrypt = try await request(.frimi, reply: .json(200, #"{"status":400,"message":"x","data":"Could not decrypt"}"#))
        XCTAssertEqual(decrypt, WalletMessages.notAvailable(.frimi))
        let done = try await request(.qplus, reply: .json(400, #"{"status":400,"message":"Transaction already completed"}"#))
        XCTAssertEqual(done, .sent)
        let number = try await request(.qplus, reply: .json(400, #"{"status":400,"message":"Invalid mobile"}"#))
        XCTAssertEqual(number, WalletMessages.checkNumber(.qplus))
        let down = try await request(.qplus, reply: .json(502, "{}"))
        XCTAssertEqual(down, WalletMessages.serviceDown(.qplus))
    }

    func testATimeoutMayHaveBeenSentSoTheSheetWaits() async throws {
        let result = try await request(.qplus, reply: .json(504, "{}"))
        XCTAssertEqual(result, .sent)
    }

    func testOfflineIsThrownAndHelaPayIsNotAvailableYet() async throws {
        let kind = await kindOf { try await self.request(.qplus, reply: .error(.notConnectedToInternet)) }
        XCTAssertEqual(kind, .network)
        let hela = try await request(.helapay, reply: .json(200, "{}"))
        XCTAssertEqual(hela, WalletMessages.notAvailable(.helapay))
    }

    func testApprovalEndsUnconfirmedAfterTheTimeout() async throws {
        StubProtocol.reset { _ in status(paid: false, "FRIMI_PENDING") }
        let clock = InstantClock()
        let outcome = try await httpClient(environment: .production, clock: clock).awaitWalletApproval(
            request: sampleRequest, transaction: sampleTransaction, wallet: .frimi, paidWith: "FriMi wallet", timeout: 120
        )
        XCTAssertEqual(outcome, .unconfirmed)
        XCTAssertEqual(clock.sleeps.reduce(0, +), 120, accuracy: 0.001)
    }

    func testApprovalIsReadFromTheWalletStatus() async throws {
        var calls = 0
        StubProtocol.reset { _ in
            calls += 1
            return calls == 1 ? status(paid: false, "CARD FAILED") : status(paid: false, "Q_PLUS_FAILED")
        }
        let outcome = try await httpClient(environment: .production).awaitWalletApproval(
            request: sampleRequest, transaction: sampleTransaction, wallet: .qplus, paidWith: "Qplus wallet", timeout: 120
        )
        XCTAssertEqual(outcome, .declined(WalletMessages.failed(.qplus)))
        XCTAssertEqual(calls, 2, "An earlier card failure does not end the wallet payment")
    }
}
