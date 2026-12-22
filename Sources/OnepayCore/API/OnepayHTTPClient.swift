import Foundation
import os

/// ``OnepayClient`` backed by the Onepay REST API.
///
/// Creates the checkout for the app's registered identity (the merchant's
/// identity hash of the bundle id, never the id itself), which returns a
/// short-lived client secret for that one transaction. With it, this client
/// asks the gateway which payment options apply, requests the hosted card
/// page, charges a card, starts FriMi and Qplus wallet payments, and fetches
/// the transaction result.
///
/// Credentials, card data and the customer's contact details are never logged.
public final class OnepayHTTPClient: OnepayClient, @unchecked Sendable {
    // Immutable after init; URLSession is thread-safe.

    public let environment: OnepayEnvironment
    /// Merchant app id.
    public let appId: String
    /// Merchant app token (`Authorization` header) of the create-checkout and
    /// status calls.
    let appToken: String
    /// The merchant's identity hash of this app, made on the merchant's server.
    let identityHash: String
    /// Per-request timeout, in seconds.
    public let timeout: TimeInterval
    /// Logs each request and response with secrets redacted.
    public let debugLogs: Bool
    /// How long ``awaitPaymentResult`` keeps asking before it gives up with
    /// ``PaymentOutcome/unconfirmed``.
    public let resultWait: TimeInterval
    /// Pause before the next status check, given how many checks were made.
    let pollInterval: @Sendable (Int) -> TimeInterval
    let clock: OnepayClock
    let session: URLSession
    let sdkBaseURLOverride: String?
    /// Read on each card payment; the UI layer supplies the screen size.
    let deviceInfo: @Sendable () -> DeviceInfo

    private static let logger = Logger(subsystem: "lk.onepay.ipg", category: "api")

    public init(
        environment: OnepayEnvironment,
        appId: String,
        appToken: String,
        identityHash: String,
        session: URLSession? = nil,
        timeout: TimeInterval = 20,
        debugLogs: Bool = false,
        resultWait: TimeInterval = 60,
        pollInterval: (@Sendable (Int) -> TimeInterval)? = nil,
        clock: OnepayClock = SystemClock(),
        deviceInfo: (@Sendable () -> DeviceInfo)? = nil,
        sdkBaseURLOverride: String? = nil
    ) {
        self.environment = environment
        self.appId = appId
        self.appToken = appToken
        self.identityHash = identityHash
        self.session = session ?? Self.makeSession()
        self.timeout = timeout
        self.debugLogs = debugLogs
        self.resultWait = resultWait
        self.pollInterval = pollInterval ?? Self.defaultPollInterval
        self.clock = clock
        self.deviceInfo = deviceInfo ?? { DeviceInfo.current() }
        self.sdkBaseURLOverride = sdkBaseURLOverride
    }

    /// No cookies, no cache, no credential storage: every call carries its
    /// own authorisation.
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    /// 2 s for the first checks, then 5 s. The status endpoint allows 120
    /// requests a minute per merchant app.
    public static let defaultPollInterval: @Sendable (Int) -> TimeInterval = { checks in checks < 5 ? 2 : 5 }

    /// Failed status checks in a row (network, timeout, server) that the
    /// polling tolerates before it gives up.
    public static let maxStatusFailures = 4

    /// The redirect target for mobile apps; the SDK never navigates to it.
    /// The hosted card page returns to it.
    public static let redirectURL = URL(string: "https://developer.onepay.lk/")!

    // The SDK service relays these calls and gives up a little before these
    // limits (answering HTTP 504), so its answer, not our clock, decides.

    /// The Onepay card service times out after 60 s.
    public static let hostedCardPageTimeout: TimeInterval = 70
    /// How long to wait for the card service to start a payment.
    public static let cardRequestTimeout: TimeInterval = 65
    /// The Qplus service answers only after Qplus itself did.
    public static let walletRequestTimeout: TimeInterval = 35

    static let identityRejected =
        "Onepay did not accept this app's identity. Check that identityHash was made on your server for this "
        + "platform and bundle id, and that the bundle id is registered with Onepay."

    private func sdkURL(_ path: String) -> URL {
        if let base = sdkBaseURLOverride { return URL(string: base + path)! }
        return environment.sdkURL(path)
    }

    private var identityProblem: String? {
        let ok = identityHash.count == 64 && identityHash.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
        return ok ? nil : "identityHash must be 64 lowercase hex characters."
    }

    // MARK: Checkout

    public func startTransaction(request: PaymentRequest) async throws -> CheckoutTransaction {
        for problems in [request.validate(), request.validateHash(), identityProblem.map { [$0] } ?? []]
        where !problems.isEmpty {
            // The customer sees a generic message; this tells the developer why.
            log("✗ start transaction: \(problems.joined(separator: " "))")
            throw OnepayAPIError(.configuration, problems.joined(separator: " "))
        }
        let c = request.customer
        // The merchant's server signs app_id, currency and amount; the hash is
        // the last field of the body.
        let body: JSON = .object([
            ("currency", .string(request.currency)),
            ("amount", JSON.amount(minor: request.amountMinor)),
            ("app_id", .string(appId)),
            ("reference", .string(request.orderId)),
            ("customer_first_name", .string(c.firstName)),
            ("customer_last_name", .string(c.lastName)),
            ("customer_phone_number", .string(c.phone)),
            ("customer_email", .string(c.email)),
            ("transaction_redirect_url", .string(Self.redirectURL.absoluteString)),
            ("sdk_identity", .string(identityHash)),
            ("hash", .string(request.checkoutHash!)),
        ])
        let json: JSON
        do {
            json = try await send(
                "create checkout", "POST", environment.checkoutURL("/checkout/sdk/"),
                headers: ["Authorization": appToken, "Content-Type": "application/json"],
                body: body
            )
        } catch let e as OnepayAPIError where e.httpStatus == 403 {
            // No registered identifier matches the identity hash.
            log("✗ create checkout: \(Self.identityRejected) (app \(appId))")
            throw OnepayAPIError(.configuration, Self.identityRejected, httpStatus: e.httpStatus,
                                 backendStatus: e.backendStatus, backendMessage: e.backendMessage)
        }
        guard let data = json["data"], let id = data["ipg_transaction_id"]?.stringValue, !id.isEmpty,
              let secret = data["client_secret"]?.stringValue, !secret.isEmpty else {
            throw OnepayAPIError(.invalid, "Create checkout response had no ipg_transaction_id or client_secret.")
        }
        let seconds = data["client_secret_expires_in"]?.intValue
        return CheckoutTransaction(
            ipgTransactionId: id, clientSecret: secret, identityHash: identityHash,
            sessionLifetime: seconds.flatMap { $0 > 0 ? TimeInterval($0) : nil }
        )
    }

    public func fetchPaymentOptions(transaction: CheckoutTransaction) async throws -> PaymentOptions {
        let json = try await send(
            "verify gateway", "POST", environment.merchantURL("/sdk/verify/"),
            headers: sessionHeaders(transaction),
            body: .object([("onepay_transaction_id", .string(transaction.ipgTransactionId))])
        )
        return try PaymentOptions.fromVerifyResponse(json)
    }

    // MARK: Card discounts (merchant host, no credentials)

    public func fetchDiscounts(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> [CardDiscount] {
        try CardDiscount.list(fromResponse: await send(
            "eligible discounts", "GET",
            environment.merchantURL("/transaction/discount/banks/", query: [("id", transaction.ipgTransactionId)]),
            headers: [:]
        ))
    }

    public func applyDiscount(request: PaymentRequest, transaction: CheckoutTransaction, discount: CardDiscount) async throws -> AppliedDiscount {
        try AppliedDiscount.fromResponse(await send(
            "apply discount", "GET",
            environment.merchantURL("/transaction/discount/apply/", query: [
                ("transaction_id", transaction.ipgTransactionId), ("discount_id", discount.discountId),
            ]),
            headers: [:]
        ))
    }

    public func resetDiscount(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> Int {
        try totalFromResetResponse(await send(
            "reset discount", "GET",
            environment.merchantURL("/transaction/discount/reset/", query: [("transaction_id", transaction.ipgTransactionId)]),
            headers: [:]
        ))
    }

    /// Headers of the calls authorised by the transaction's client secret,
    /// which only works together with the identity hash it was issued for.
    private func sessionHeaders(_ t: CheckoutTransaction) -> [String: String] {
        [
            "Authorization": "Bearer \(t.clientSecret)",
            "X-Onepay-Sdk-Identifier": t.identityHash,
            "Content-Type": "application/json",
        ]
    }

    // MARK: Transport

    /// Sends a request and returns the decoded JSON object, mapping every
    /// failure to an ``OnepayAPIError``.
    func send(
        _ name: String, _ method: String, _ url: URL,
        headers: [String: String], body: JSON? = nil,
        timeout: TimeInterval? = nil, checkBodyStatus: Bool = true
    ) async throws -> JSON {
        log("→ \(name): \(method) \(url.absoluteString)")
        log("  headers: \(Self.redactHeaders(headers))")
        if let body { log("  body: \(Self.maskBody(body))") }
        let started = Date()
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        let limit = timeout ?? self.timeout
        urlRequest.timeoutInterval = limit
        for (k, v) in headers { urlRequest.setValue(v, forHTTPHeaderField: k) }
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { urlRequest.httpBody = body.data }
        let req = urlRequest

        let data: Data
        let response: HTTPURLResponse
        do {
            let session = self.session
            (data, response) = try await withTimeout(
                seconds: limit,
                timeoutError: OnepayAPIError(.timeout, "The request timed out.")
            ) {
                let (d, r) = try await session.data(for: req)
                guard let http = r as? HTTPURLResponse else {
                    throw OnepayAPIError(.network, "Not an HTTP response.")
                }
                return (d, http)
            }
        } catch let e as OnepayAPIError {
            log("✗ \(name): \(e.message) after \(ms(since: started)) ms")
            throw e
        } catch let e as URLError {
            if e.code == .cancelled, Task.isCancelled { throw CancellationError() }
            if e.code == .timedOut {
                log("✗ \(name): timed out after \(ms(since: started)) ms")
                throw OnepayAPIError(.timeout, "The request timed out.")
            }
            log("✗ \(name): network error: \(e.code.rawValue)")
            throw OnepayAPIError(.network, e.localizedDescription)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw OnepayAPIError(.network, error.localizedDescription)
        }
        let code = response.statusCode
        log("← \(name): HTTP \(code) in \(ms(since: started)) ms")
        log("  body: \((try? JSON.parse(data)).map(Self.maskBody) ?? "<not json>")")

        let failure = (200..<300).contains(code) ? nil : Self.errorBody(data)
        func error(_ kind: OnepayAPIError.Kind, _ message: String) -> OnepayAPIError {
            OnepayAPIError(kind, message, httpStatus: code, backendStatus: failure?.status, backendMessage: failure?.message)
        }
        if code == 401 || code == 403 {
            throw error(.unauthorized, "Credentials were rejected (HTTP \(code)). The payment session may have expired.")
        }
        if code == 408 || code == 504 {
            // The server (or a gateway in front of it) gave up waiting.
            throw error(.timeout, "The server timed out (HTTP \(code)).")
        }
        if code >= 500 { throw error(.server, "HTTP \(code).") }
        if code == 400 {
            // The API rejected the request itself. Retrying cannot help.
            throw error(.configuration, Self.rejectionReason(data))
        }
        guard let decoded = try? JSON.parse(data) else {
            throw error(.invalid, "Response was not JSON (HTTP \(code)).")
        }
        guard decoded.isObject else { throw error(.invalid, "Response was not a JSON object.") }
        // The API repeats the status in the body.
        let status = decoded["status"]?.intValue
        if !(200..<300).contains(code) || (checkBodyStatus && status != nil && status != 200) {
            throw error(status == 400 ? .configuration : .server,
                        decoded["message"]?.stringValue ?? "Request failed (HTTP \(code)).")
        }
        return decoded
    }

    private func ms(since date: Date) -> Int { Int(Date().timeIntervalSince(date) * 1000) }

    static func errorBody(_ data: Data) -> (status: Int?, message: String?)? {
        guard let body = try? JSON.parse(data), body.isObject else { return (nil, nil) }
        return (body["status"]?.intValue, body["message"]?.stringValue)
    }

    /// The body's `message` and `error` of an HTTP 400, for the developer.
    static func rejectionReason(_ data: Data) -> String {
        let fallback = "The request was rejected by Onepay (HTTP 400)."
        guard let body = try? JSON.parse(data), body.isObject else { return fallback }
        let parts = ["message", "error"].compactMap { body[$0]?.stringValue?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? fallback : parts.joined(separator: ": ")
    }

    // MARK: Debug logging

    func log(_ message: @autoclosure () -> String) {
        guard debugLogs else { return }
        let text = message()
        // Already redacted and masked, so it is safe to show in Console.
        Self.logger.debug("[OnepayIPG] \(text, privacy: .public)")
    }

    static let secretHeaders: Set<String> = ["authorization", "x-onepay-sdk-identifier"]

    static func redactHeaders(_ headers: [String: String]) -> String {
        headers.keys.sorted().map { k in
            "\(k): \(secretHeaders.contains(k.lowercased()) ? "<redacted>" : headers[k]!)"
        }.joined(separator: ", ")
    }

    /// Keys whose values never reach the log: credentials, card data and the
    /// customer's contact details.
    static let maskedKeys: Set<String> = [
        "hash", "hash_salt", "sdk_identity", "client_secret", "app_token",
        "customer_phone_number", "customer_email", "phone_number", "card", "token",
    ]

    static func maskBody(_ body: JSON) -> String {
        func mask(_ v: JSON) -> JSON {
            switch v {
            case let .object(pairs): return .object(pairs.map { ($0.0, maskedKeys.contains($0.0) ? "<masked>" : mask($0.1)) })
            case let .array(items): return .array(items.map(mask))
            default: return v
            }
        }
        return mask(body).encoded
    }

    // MARK: Hosted card page (PAYCORP)

    public func requestHostedCardPage(request: PaymentRequest, transaction: CheckoutTransaction) async throws -> HostedChallenge {
        let json = try await send(
            "request card page", "POST", sdkURL("/card/hosted-page/"),
            headers: sessionHeaders(transaction),
            // The SDK service takes the transaction from the client secret.
            body: .object([]),
            timeout: Self.hostedCardPageTimeout
        )
        let data = json["responseData"]
        // Only ever load an https page in the sheet.
        guard let text = data?["paymentPageUrl"]?.stringValue, let page = URL(string: text),
              page.scheme == "https", !(page.host ?? "").isEmpty else {
            throw OnepayAPIError(.invalid, "Card page response had no https paymentPageUrl.")
        }
        let reqId = data?["reqid"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? transaction.ipgTransactionId
        return HostedChallenge(sessionId: reqId, returnURL: Self.redirectURL, url: page)
    }

    // MARK: Own card form (MPGS)

    public func chargeCard(
        request: PaymentRequest, transaction: CheckoutTransaction, providerId: Int,
        card: CardDetails, saveCard: Bool
    ) async throws -> CardChargeResult {
        let route = CardRoute.forNumber(card.number)
        let encrypted: String
        do {
            encrypted = try CardEncryption.encryptCard(card, publicKeyPEM: environment.cardEncryptionPublicKey)
        } catch {
            // Never include card data in the message.
            throw OnepayAPIError(.configuration, "The card details could not be encrypted.")
        }
        // The SDK service adds the transaction, app and order reference from
        // the client secret.
        let body: JSON = .object([
            ("provider_id", .int(providerId)),
            ("gateway_type", .string(route.gatewayType)),
            ("card_type", .string(route.cardType)),
            ("card_brand", .string(route.cardBrand)),
            ("card", .string(encrypted)),
            ("device", deviceInfo().json),
        ])
        let json: JSON
        do {
            json = try await send(
                "card payment", "POST", sdkURL("/card/charge/"),
                headers: sessionHeaders(transaction), body: body,
                timeout: Self.cardRequestTimeout,
                // The body's status is interpreted below.
                checkBodyStatus: false
            )
        } catch let e as OnepayAPIError {
            // No answer at all (offline, timeout) stays an error; any HTTP
            // error from the card service is a failure the customer reads.
            if e.httpStatus == nil || e.kind == .timeout { throw e }
            log("  card service error: status \(e.backendStatus.map(String.init) ?? "nil"), message \(e.backendMessage ?? "nil")")
            return .finished(.declined(Self.failure(status: e.backendStatus, message: e.backendMessage) ?? Self.gatewayError))
        }
        return try interpretCardResponse(json, transaction: transaction)
    }

    // Statuses of the card service's `status` field. 1000 is success; the
    // rest are failures (with HTTP 200 as well as 400).
    static let successStatus = 1000
    static let initiateFailedStatus = 1003
    static let unsubscribedStatus = 1002
    static let initiateFailedMessage = "card_payment_initiate_failed"

    static let merchantUnavailable = Declined(
        title: "Card payments unavailable",
        message: "This merchant cannot take card payments right now. No money was taken. Please use another payment method.",
        code: Declined.merchantUnavailableCode
    )

    static let checkCardDetails = Declined(
        title: "Check your card details",
        message: "We could not process this card. Please recheck the card number, expiry date and security code, "
            + "then try again. No money was taken.",
        code: initiateFailedMessage
    )

    static let gatewayError = Declined(
        title: "Payment service unavailable",
        message: "The payment gateway could not process this payment right now. No money was taken. Please try again "
            + "in a moment, or use another payment method.",
        code: Declined.gatewayErrorCode
    )

    static let rejectedByBank = Declined(
        title: "Card declined",
        message: "Your bank didn't accept this card. No money was taken. Try another card or a different payment method.",
        code: "rejected_by_bank"
    )

    /// The failure a card service status / message stands for, or nil when
    /// they do not describe one.
    static func failure(status: Int?, message: String?) -> Declined? {
        if status == initiateFailedStatus || message == initiateFailedMessage { return checkCardDetails }
        if status == unsubscribedStatus { return merchantUnavailable }
        if status == nil || status == successStatus || status == 200 { return nil }
        return gatewayError
    }

    /// Reads the card service's answer:
    ///
    /// * `data.acs_url` + `data.acs_creq`: 3-D Secure is needed.
    /// * `data.redirect_url`: the payment finished without 3-D Secure.
    /// * empty `data`: accepted, the result arrives later.
    /// * any other `data`: the bank rejected the card.
    func interpretCardResponse(_ json: JSON, transaction: CheckoutTransaction) throws -> CardChargeResult {
        let status = json["status"]?.lenientInt
        let data = json["data"]
        if let failure = Self.failure(status: status, message: json["message"]?.stringValue) {
            // A generic failure that carries data (e.g. 1005 "Authentication
            // Failed") means the bank rejected the card.
            if failure == Self.gatewayError, let pairs = data?.objectValue, !pairs.isEmpty {
                return .finished(.declined(Self.rejectedByBank))
            }
            log("  card service failure: status \(status.map(String.init) ?? "nil"), \(json["message"]?.interpolated ?? "")")
            return .finished(.declined(failure))
        }
        guard let data, data != .null, !(data.objectValue?.isEmpty ?? false) else { return .pending }
        guard data.isObject else {
            throw OnepayAPIError(.invalid, "Card service response had an unexpected data field.")
        }
        if let redirect = data["redirect_url"]?.stringValue, !redirect.isEmpty { return .pending }
        let acsURL = data["acs_url"]
        let creq = data["acs_creq"]
        if (acsURL != nil && acsURL != .null) || (creq != nil && creq != .null) {
            guard let acs = acsURL?.stringValue.flatMap(URL.init(string:)), acs.scheme == "https",
                  let host = acs.host, !host.isEmpty,
                  let creqText = creq?.stringValue, !creqText.isEmpty else {
                throw OnepayAPIError(.invalid, "Card service returned an invalid 3-D Secure challenge.")
            }
            return .challengeRequired(HostedChallenge(
                sessionId: transaction.ipgTransactionId,
                returnURL: Self.redirectURL,
                html: Self.threeDSForm(acs: acs, creq: creqText),
                displayHost: host
            ))
        }
        return .finished(.declined(Self.rejectedByBank))
    }

    /// The page that posts the 3-D Secure challenge request (`creq`) to the
    /// bank's ACS as soon as it loads.
    static func threeDSForm(acs: URL, creq: String) -> String {
        "<!DOCTYPE html><html><head>"
            + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            + "</head><body onload=\"document.forms[0].submit()\">"
            + "<form method=\"POST\" action=\"\(escapeAttribute(acs.absoluteString))\">"
            + "<input type=\"hidden\" name=\"creq\" value=\"\(escapeAttribute(creq))\">"
            + "<noscript><button type=\"submit\">Continue</button></noscript>"
            + "</form></body></html>"
    }

    static func escapeAttribute(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Transaction result

    public func checkPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome? {
        try await fetchStatus(transaction).toOutcome(request: request, paidWith: paidWith, now: clock.now)
    }

    private func fetchStatus(_ transaction: CheckoutTransaction) async throws -> TransactionStatus {
        let json = try await send(
            "transaction status", "POST", environment.checkoutURL("/transaction/status/"),
            headers: ["Authorization": appToken, "Content-Type": "application/json"],
            body: .object([("app_id", .string(appId)), ("onepay_transaction_id", .string(transaction.ipgTransactionId))])
        )
        let status = try TransactionStatus.fromResponse(json)
        log("  transaction status: \(status.state.rawValue) (\(status.rawStatus ?? "nil"))")
        return status
    }

    public func awaitPaymentResult(request: PaymentRequest, transaction: CheckoutTransaction, paidWith: String) async throws -> PaymentOutcome {
        let started = clock.now
        var checks = 0
        var failures = 0
        while true {
            do {
                if let outcome = try await checkPaymentResult(request: request, transaction: transaction, paidWith: paidWith) {
                    return outcome
                }
                failures = 0
            } catch let e as OnepayAPIError {
                // A bad token or request will not fix itself; a dropped
                // connection or a busy server might.
                let transient = e.kind == .network || e.kind == .timeout || e.kind == .server
                failures += 1
                if !transient || failures >= Self.maxStatusFailures { throw e }
            }
            checks += 1
            if clock.now.timeIntervalSince(started) >= resultWait { return .unconfirmed }
            try await clock.sleep(seconds: pollInterval(checks))
        }
    }

    public func completeHostedChallenge(
        request: PaymentRequest, transaction: CheckoutTransaction, challenge: HostedChallenge,
        returnedURL: URL, paidWith: String
    ) async throws -> PaymentOutcome {
        try await awaitPaymentResult(request: request, transaction: transaction, paidWith: paidWith)
    }

    // MARK: Wallets (FriMi, Qplus)

    /// What a wallet's own values in `transaction_status` start with, by
    /// provider key. A wallet missing here has no charge call yet (HelaPay).
    static let walletStatusPrefix = ["FRIMI": "FRIMI", "Q-PLUS": "Q_PLUS"]

    public func requestWalletPayment(
        request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider, phoneNational: String
    ) async throws -> WalletRequestResult {
        // Wallets expect the ten-digit form, 0771234567, however it was typed.
        let mobile = phoneNational.hasPrefix("0") ? phoneNational : "0" + phoneNational
        let url: URL
        let phone: String
        switch wallet.providerKey.uppercased() {
        case "FRIMI":
            guard environment.frimiAvailable else {
                log("✗ FriMi request: FriMi only works in production.")
                return WalletMessages.notAvailable(wallet)
            }
            url = sdkURL("/wallet/frimi/")
            do {
                phone = try CardEncryption.encryptPhoneNumber(mobile, publicKeyPEM: environment.cardEncryptionPublicKey)
            } catch {
                return WalletMessages.notAvailable(wallet)
            }
        case "Q-PLUS":
            url = sdkURL("/wallet/qplus/")
            phone = mobile
        default:
            log("✗ \(wallet.name) request: not implemented yet.")
            return WalletMessages.notAvailable(wallet)
        }
        let json: JSON
        do {
            json = try await send(
                "\(wallet.name) request", "POST", url,
                headers: sessionHeaders(transaction),
                body: .object([("phone_number", .string(phone))]),
                timeout: Self.walletRequestTimeout,
                // FriMi reports errors with HTTP 200 and Qplus success is 201.
                checkBodyStatus: false
            )
        } catch let e as OnepayAPIError {
            // It may have reached the wallet app. Sending another could charge
            // twice, so wait for the result instead.
            if e.kind == .timeout { return .sent }
            guard let http = e.httpStatus else { throw e }
            return http == 400 ? Self.walletRejection(wallet, message: e.backendMessage, data: nil) : WalletMessages.serviceDown(wallet)
        }
        switch json["status"]?.lenientInt {
        case 200?, 201?: return .sent
        case 400?: return Self.walletRejection(wallet, message: json["message"]?.stringValue, data: json["data"])
        default: return WalletMessages.serviceDown(wallet)
        }
    }

    /// Turns a wallet service's 400 into something the customer can act on.
    static func walletRejection(_ wallet: WalletProvider, message: String?, data: JSON?) -> WalletRequestResult {
        let m = (message ?? "").lowercased()
        // Qplus: this transaction is paid already; the status check will say so.
        if m.contains("already completed") { return .sent }
        if m.contains("inactive") { return WalletMessages.notRegistered(wallet) }
        // Not the customer's number: an unknown transaction, or a public key
        // that does not match the service's.
        if m.contains("transaction not found") || (data?.interpolated ?? "").lowercased().contains("decrypt") {
            return WalletMessages.notAvailable(wallet)
        }
        return WalletMessages.checkNumber(wallet)
    }

    public func awaitWalletApproval(
        request: PaymentRequest, transaction: CheckoutTransaction, wallet: WalletProvider,
        paidWith: String, timeout: TimeInterval
    ) async throws -> PaymentOutcome {
        guard let prefix = Self.walletStatusPrefix[wallet.providerKey.uppercased()] else {
            throw OnepayAPIError(.configuration, "This payment call is not implemented in the HTTP client yet.")
        }
        // Wall-clock time: the customer is in the wallet app, where this app
        // may be suspended.
        let deadline = clock.now.addingTimeInterval(timeout)
        var checks = 0
        var failures = 0
        while true {
            let last = clock.now >= deadline
            do {
                let status = try await fetchStatus(transaction)
                if let outcome = status.toWalletOutcome(
                    request: request, paidWith: paidWith, wallet: wallet, statusPrefix: prefix, now: clock.now
                ) {
                    return outcome
                }
                if last { return .unconfirmed }
                failures = 0
            } catch let e as OnepayAPIError {
                if e.kind == .unauthorized || e.kind == .configuration { throw e }
                // Keep asking until the time is up; then allow a few more
                // tries, as the connection is often still coming back.
                failures += 1
                if last && failures >= Self.maxStatusFailures { return .unconfirmed }
            }
            checks += 1
            let left = deadline.timeIntervalSince(clock.now)
            let pause = pollInterval(checks)
            // Check once right when the time is up.
            try await clock.sleep(seconds: left > 0 && left < pause ? left : pause)
        }
    }
}
