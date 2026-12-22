@testable import OnepayCore
import Security
import XCTest

final class JSONTests: XCTestCase {
    func testAmountIsWrittenTheWayTheBackendSignsIt() {
        XCTAssertEqual(JSON.amount(minor: 10000).encoded, "100.0")
        XCTAssertEqual(JSON.amount(minor: 202010).encoded, "2020.1")
        XCTAssertEqual(JSON.amount(minor: 202015).encoded, "2020.15")
        XCTAssertEqual(JSON.amount(minor: 202005).encoded, "2020.05")
        XCTAssertEqual(JSON.amount(minor: 9_999_999_999).encoded, "99999999.99")
    }

    func testObjectsKeepTheirKeyOrder() {
        let json: JSON = ["b": 1, "a": "x", "hash": "last"]
        XCTAssertEqual(json.encoded, #"{"b":1,"a":"x","hash":"last"}"#)
    }

    func testParsingTellsBooleansFromNumbers() throws {
        let json = try JSON.parse(Data(#"{"t":true,"one":1,"half":0.5,"s":"10"}"#.utf8))
        XCTAssertEqual(json["t"], .bool(true))
        XCTAssertEqual(json["one"], .int(1))
        XCTAssertEqual(json["half"], .double(0.5))
        XCTAssertEqual(json["s"]?.lenientNumber, 10)
    }

    func testStringsAreEscaped() {
        XCTAssertEqual(JSON.string("a\"b\\c\n").encoded, #""a\"b\\c\n""#)
    }
}

final class PaymentRequestTests: XCTestCase {
    func testAValidRequestHasNoProblems() {
        XCTAssertEqual(sampleRequest.validate(), [])
        XCTAssertEqual(sampleRequest.validateHash(), [])
    }

    func testFieldRules() {
        XCTAssertEqual(PaymentRequest.validateFields(orderId: "OT-88213456", amountMinor: 9999, currency: "LKR"),
                       ["amount: For LKR, the minimum value is 100."])
        XCTAssertEqual(PaymentRequest.validateFields(orderId: "OT-88213456", amountMinor: 100, currency: "USD"), [])
        XCTAssertEqual(PaymentRequest.validateFields(orderId: "OT-1", amountMinor: 10000, currency: "LKR"),
                       ["orderId: Must be 10-21 characters (got 4)."])
        XCTAssertEqual(PaymentRequest.validateFields(orderId: "  ", amountMinor: 10000, currency: "LKR"),
                       ["orderId: This field may not be blank."])
        XCTAssertEqual(PaymentRequest.validateFields(orderId: "OT-88213456", amountMinor: 10000, currency: "XYZ").first?
            .hasPrefix("currency: \"XYZ\" is not supported."), true)
        XCTAssertEqual(PaymentRequest.validateFields(orderId: "OT-88213456", amountMinor: 10_000_000_000, currency: "LKR"),
                       ["amount: The maximum value is 99,999,999.99."])
    }

    func testCustomerRules() {
        let c = CustomerInfo(firstName: " ", lastName: "D", phone: "", email: "nope")
        XCTAssertEqual(c.validate(), [
            "customer.firstName: This field may not be blank.",
            "customer.phone: This field may not be blank.",
            "customer.email: Enter a valid email address.",
        ])
    }

    func testHashRules() {
        var r = sampleRequest
        r.checkoutHash = nil
        XCTAssertEqual(r.validateHash(), ["checkoutHash: This field is required. Create it on your server."])
        r.checkoutHash = "abc"
        XCTAssertEqual(r.validateHash(), ["checkoutHash: Must be 64 hex characters."])
    }

    func testDecimalAmountsRoundToTheMinorUnit() {
        let c = sampleRequest.customer
        XCTAssertEqual(PaymentRequest(merchantName: "S", orderId: "OT-88213456", amount: Decimal(string: "128.14")!, customer: c).amountMinor, 12814)
        XCTAssertEqual(PaymentRequest(merchantName: "S", orderId: "OT-88213456", amount: Decimal(string: "2020.10")!, customer: c).amountMinor, 202010)
        XCTAssertEqual(PaymentRequest(merchantName: "S", orderId: "OT-88213456", amount: Decimal(string: "0.005")!, customer: c).amountMinor, 1)
    }

    func testInitials() {
        XCTAssertEqual(sampleRequest.initials, "OL")
        var r = sampleRequest
        r.merchantInitials = "xy"
        XCTAssertEqual(r.initials, "XY")
    }

    func testCardDetailsNeverPrintTheNumber() {
        let card = CardDetails(number: "4242424242424242", expiryMonth: 12, expiryYear: 2039, cvv: "123")
        XCTAssertEqual("\(card)", "CardDetails(••••4242)")
        var dumped = ""
        dump(card, to: &dumped)
        XCTAssertFalse(dumped.contains("424242424242"))
        XCTAssertFalse(dumped.contains("123"))
    }

    func testTheTransactionHidesItsSecret() {
        XCTAssertFalse(sampleTransaction.description.contains("ocs_TEST"))
        XCTAssertFalse(sampleTransaction.description.contains(identityHash))
    }
}

final class CardInputTests: XCTestCase {
    func testBrands() {
        XCTAssertEqual(CardBrand.detect("4242"), .visa)
        XCTAssertEqual(CardBrand.detect("5555"), .mastercard)
        XCTAssertEqual(CardBrand.detect("2223"), .mastercard)
        XCTAssertEqual(CardBrand.detect("3782"), .amex)
        XCTAssertEqual(CardBrand.detect("3056"), .diners)
        XCTAssertEqual(CardBrand.detect("6011"), .discover)
        XCTAssertNil(CardBrand.detect("9"))
        XCTAssertNil(CardBrand.detect(""))
    }

    func testLuhn() {
        XCTAssertTrue(passesLuhn("4242 4242 4242 4242"))
        XCTAssertFalse(passesLuhn("4242 4242 4242 4241"))
        XCTAssertFalse(passesLuhn("4242"))
    }

    func testExpiry() {
        let now = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 17).date!
        XCTAssertTrue(isExpiryValid("12 / 26", now: now))
        XCTAssertFalse(isExpiryValid("11 / 26", now: now))
        XCTAssertFalse(isExpiryValid("13 / 30", now: now))
        XCTAssertTrue(isExpiryValid("01 / 27", now: now))
    }

    func testFormatting() {
        XCTAssertEqual(formatCardNumber("42424242424242424242"), "4242 4242 4242 4242 424")
        XCTAssertEqual(formatExpiry("1239"), "12 / 39")
        XCTAssertEqual(formatExpiry("1"), "1")
        XCTAssertEqual(formatPhone("0771234567"), "77 123 4567")
        XCTAssertEqual(formatPhone("+94 77 123 4567"), "77 123 4567")
        XCTAssertEqual(formatAmount(202010), "2,020.10")
        XCTAssertEqual(formatAmount(99_999_999_99), "99,999,999.99")
        XCTAssertEqual(formatAmount(5), "0.05")
        XCTAssertEqual(formatMoney(10000, currency: "LKR"), "LKR 100.00")
    }

    func testRoutes() {
        XCTAssertEqual(CardRoute.forNumber("4242").gatewayType, "MASTERCARD")
        XCTAssertEqual(CardRoute.forNumber("5555").cardBrand, "MasterCard")
        XCTAssertEqual(CardRoute.forNumber("3782").gatewayType, "NTB-AMEX")
        XCTAssertEqual(CardRoute.forNumber("6011").cardBrand, "Amex")
    }
}

final class PaymentMethodsTests: XCTestCase {
    private func keys(_ names: [String]) -> [ProviderKey] {
        names.enumerated().map { ProviderKey(id: $0.offset + 1, key: $0.element) }
    }

    func testOwnCardAndWallets() {
        let m = PaymentMethods.resolve(keys(["MASTERCARD", "FRIMI", "Q-PLUS", "KOKOPAY", "GPAY-LKR"]),
                                       supportedWallets: WalletProvider.defaults)
        XCTAssertEqual(m.cardFlow, .own)
        XCTAssertEqual(m.wallets.map(\.id), ["frimi", "qplus"])
        XCTAssertEqual(m.providerId(for: "MASTERCARD"), 1)
        XCTAssertFalse(m.splitCard)
    }

    func testHostedCard() {
        let m = PaymentMethods.resolve(keys(["PAYCORP"]), supportedWallets: [])
        XCTAssertEqual(m.cardFlow, .hosted)
        XCTAssertTrue(m.wallets.isEmpty)
    }

    func testPaycorpWithAmexSplitsTheCardRow() {
        let m = PaymentMethods.resolve(keys(["PAYCORP", "NTB-AMEX"]), supportedWallets: [])
        XCTAssertTrue(m.splitCard)
        XCTAssertEqual(m.cardFlow, .own)
        XCTAssertFalse(m.acceptsCardGateway("MASTERCARD"))
        XCTAssertEqual(m.providerId(for: "NTB-AMEX"), 2)
    }

    func testUnknownKeysAreIgnored() {
        XCTAssertTrue(PaymentMethods.resolve(keys(["KOKOPAY", "GPAY-LKR"]), supportedWallets: WalletProvider.defaults).isEmpty)
    }
}

final class DiscountTests: XCTestCase {
    func testListParsesTextNumbersAndSkipsIncompleteEntries() throws {
        let json = try JSON.parse(Data("""
        {"data":[
          {"discount_id":"D1","bank_name":"Sample Bank","bank_logo":"https://x.lk/l.png","discount_percentage":"12.5",
           "amount_before_discount":"1,000.00","amount_after_discount":875,"bins":["424242", 41111111],
           "card_type":"CREDIT","payment_method":"VISA","bank_id":3},
          {"discount_id":"","amount_before_discount":1,"amount_after_discount":1,"discount_percentage":1},
          {"discount_id":"D3","bank_official_name":"Hill Bank","bank_logo":"http://insecure","discount_percentage":10,
           "amount_before_discount":100,"amount_after_discount":90}
        ]}
        """.utf8))
        let list = try CardDiscount.list(fromResponse: json)
        XCTAssertEqual(list.map(\.discountId), ["D1", "D3"])
        XCTAssertEqual(list[0].amountBeforeMinor, 100_000)
        XCTAssertEqual(list[0].amountAfterMinor, 87_500)
        XCTAssertEqual(list[0].percentLabel, "12.5")
        XCTAssertEqual(list[0].bins, ["424242", "41111111"])
        XCTAssertEqual(list[0].cardLabel, "Visa credit card")
        XCTAssertEqual(list[0].initials, "SB")
        XCTAssertNotNil(list[0].bankLogo)
        XCTAssertEqual(list[1].bankName, "Hill Bank")
        XCTAssertNil(list[1].bankLogo, "Only https logos are loaded")
        XCTAssertEqual(list[1].percentLabel, "10")
    }

    func testCardMatching() {
        XCTAssertEqual(matchDiscountCard("4242", bins: ["424242"]), .unchecked)
        XCTAssertEqual(matchDiscountCard("4242 42", bins: ["424242"]), .matches)
        XCTAssertEqual(matchDiscountCard("5555 55", bins: ["424242"]), .mismatch)
        XCTAssertEqual(matchDiscountCard("5234 56", bins: ["52345678"]), .unchecked, "May still grow into the 8-digit range")
        XCTAssertEqual(matchDiscountCard("5234 5678 9", bins: ["52345678"]), .matches)
        XCTAssertEqual(matchDiscountCard("4242 4242", bins: []), .unchecked)
    }

    func testResetMustConfirmTheFullAmount() throws {
        XCTAssertEqual(try totalFromResetResponse(try JSON.parse(Data(#"{"data":{"is_discount":false,"total_payable_amount":"100.00"}}"#.utf8))), 10000)
        XCTAssertThrowsError(try totalFromResetResponse(try JSON.parse(Data(#"{"data":{"is_discount":true,"total_payable_amount":100}}"#.utf8))))
    }

    func testApplyNeedsATotal() throws {
        XCTAssertThrowsError(try AppliedDiscount.fromResponse(try JSON.parse(Data(#"{"data":{}}"#.utf8))))
        let applied = try AppliedDiscount.fromResponse(try JSON.parse(Data(
            #"{"data":{"discount_id":"D1","total_payable_amount":"85.00","discount_amount":15,"bank_bins":["424242"]}}"#.utf8)))
        XCTAssertEqual(applied.totalPayableMinor, 8500)
        XCTAssertEqual(applied.discountMinor, 1500)
    }
}

final class TransactionStatusTests: XCTestCase {
    func testClassification() {
        XCTAssertEqual(TransactionStatus.classify(paid: true, transactionStatus: "CARD FAILED"), .paid)
        XCTAssertEqual(TransactionStatus.classify(paid: false, transactionStatus: "CARD FAILED"), .failed)
        XCTAssertEqual(TransactionStatus.classify(paid: false, transactionStatus: "FRIMI_TIMED_OUT"), .failed)
        XCTAssertEqual(TransactionStatus.classify(paid: false, transactionStatus: "PENDING"), .pending)
        XCTAssertEqual(TransactionStatus.classify(paid: false, transactionStatus: nil), .pending)
        XCTAssertEqual(TransactionStatus.classify(paid: false, transactionStatus: "SOMETHING NEW"), .pending)
    }

    func testAnEarlierCardFailureDoesNotEndAWalletPayment() {
        let status = TransactionStatus(state: .failed, ipgTransactionId: "X", rawStatus: "CARD FAILED")
        XCTAssertNil(status.toWalletOutcome(request: sampleRequest, paidWith: "FriMi wallet", wallet: .frimi, statusPrefix: "FRIMI"))
        let own = TransactionStatus(state: .failed, ipgTransactionId: "X", rawStatus: "FRIMI_TIMED_OUT")
        XCTAssertEqual(own.toWalletOutcome(request: sampleRequest, paidWith: "FriMi wallet", wallet: .frimi, statusPrefix: "FRIMI"),
                       .declined(WalletMessages.timedOut(.frimi)))
    }

    func testPaidOnIsRead() throws {
        let json = try JSON.parse(Data(#"{"data":{"status":true,"ipg_transaction_id":"T1","amount":20.5,"currency":"LKR","paid_on":"2021-10-05 11:16:42"}}"#.utf8))
        let status = try TransactionStatus.fromResponse(json)
        guard case let .paid(receipt)? = status.toOutcome(request: sampleRequest, paidWith: "VISA ending 4242") else {
            return XCTFail("Expected paid")
        }
        XCTAssertEqual(receipt.amountMinor, 2050)
        XCTAssertEqual(receipt.reference, "T1")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: receipt.paidAt)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2021, 10, 5, 11, 16])
    }
}

final class CardEncryptionTests: XCTestCase {
    /// A fresh 2048-bit key pair with its public half as an SPKI PEM, like
    /// the card service's key.
    private func keyPair() throws -> (SecKey, String) {
        var error: Unmanaged<CFError>?
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        let privateKey = try XCTUnwrap(SecKeyCreateRandomKey(attributes as CFDictionary, &error))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        let pkcs1 = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, &error) as Data?)
        // rsaEncryption AlgorithmIdentifier + BIT STRING wrapper.
        let algorithm: [UInt8] = [0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]
        let bits = [0x03] + derLength(pkcs1.count + 1) + [0x00] + [UInt8](pkcs1)
        let spki = [0x30] + derLength(algorithm.count + bits.count) + algorithm + bits
        let pem = "-----BEGIN PUBLIC KEY-----\n" + Data(spki).base64EncodedString(options: .lineLength64Characters)
            + "\n-----END PUBLIC KEY-----"
        return (privateKey, pem)
    }

    private func derLength(_ n: Int) -> [UInt8] {
        n < 0x80 ? [UInt8(n)] : n <= 0xFF ? [0x81, UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 0xFF)]
    }

    private func decrypt(_ base64: String, _ key: SecKey) throws -> String {
        var error: Unmanaged<CFError>?
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        let plain = try XCTUnwrap(SecKeyCreateDecryptedData(key, .rsaEncryptionOAEPSHA1, data as CFData, &error) as Data?)
        return String(decoding: plain, as: UTF8.self)
    }

    func testCardsAreEncryptedWithOAEPSHA1AsTheServiceExpects() throws {
        let (privateKey, pem) = try keyPair()
        let card = CardDetails(number: "4242424242424242", expiryMonth: 3, expiryYear: 2039, cvv: "123", holderName: "  john   doe ")
        let cipher = try CardEncryption.encryptCard(card, publicKeyPEM: pem)
        XCTAssertEqual(Data(base64Encoded: cipher)?.count, 256)
        XCTAssertEqual(try decrypt(cipher, privateKey),
                       #"{"month":"03","year":"39","nameOnCard":"JOHN DOE","number":"4242424242424242","securityCode":"123"}"#)
    }

    func testPhoneNumbersAreEncryptedAsAJSONString() throws {
        let (privateKey, pem) = try keyPair()
        XCTAssertEqual(try decrypt(try CardEncryption.encryptPhoneNumber("0772121315", publicKeyPEM: pem), privateKey), #""0772121315""#)
    }

    func testTheOnepayKeyLoads() throws {
        XCTAssertNoThrow(try CardEncryption.publicKey(fromPEM: OnepayEnvironment.production.cardEncryptionPublicKey))
        let cipher = try CardEncryption.encryptPhoneNumber("0771234567", publicKeyPEM: OnepayEnvironment.sandbox.cardEncryptionPublicKey)
        XCTAssertEqual(Data(base64Encoded: cipher)?.count, 256)
    }

    func testLongNamesAreCut() {
        XCTAssertEqual(CardEncryption.cleanName(String(repeating: "a", count: 60)).count, 45)
        XCTAssertEqual(CardEncryption.cleanName(nil), "")
    }

    func testABadKeyIsRejected() {
        XCTAssertThrowsError(try CardEncryption.publicKey(fromPEM: "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----"))
    }
}
