import Foundation

/// Which Onepay backend the SDK talks to.
public enum OnepayEnvironment: String, Sendable, CaseIterable {
    /// UAT backend. Safe for testing; no real money moves.
    case sandbox
    /// Live backend. Payments move real money.
    case production

    // Each base URL holds everything its endpoints share, so the paths in
    // OnepayHTTPClient start after it.

    /// Base of the checkout and transaction status API: `https://<host>/v3`.
    public var checkoutBaseURL: String {
        switch self {
        case .sandbox: return "https://onepay-api-manager-uat.onepayapi.lk/v3"
        case .production: return "https://api.onepay.lk/v3"
        }
    }

    /// Base of the SDK verify and card discount APIs: `https://<host>/v3/gateway`.
    public var merchantBaseURL: String {
        switch self {
        case .sandbox: return "https://onepay-merchant-uat-v3.onepayapi.lk/v3/gateway"
        case .production: return "https://onepay-merchant.onepayapi.lk/v3/gateway"
        }
    }

    /// Base of the Onepay SDK service, which takes the session's client
    /// secret and starts card and wallet payments: `https://<host>/api/v1/sdk`.
    public var sdkBaseURL: String {
        switch self {
        case .sandbox:
            return "https://plugin-be-uat-hyf8d9evcebpfzfp.southeastasia-01.azurewebsites.net/api/v1/sdk"
        case .production: return "https://plugin-be-v2.onepay.lk/api/v1/sdk"
        }
    }

    /// RSA public key (PEM) card details and FriMi phone numbers are
    /// encrypted with. Not a secret; the same in both environments.
    public var cardEncryptionPublicKey: String { Self.publicKey }

    /// Whether FriMi payments exist in this environment (there is no FriMi
    /// UAT service).
    public var frimiAvailable: Bool { self == .production }

    static let publicKey = """
    -----BEGIN PUBLIC KEY-----
    MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAuU5jIuZ00tSfszJR6H4i
    fAelmPJoHa+ybYQ5WkdyGh7Xy9ulX8rjgtUIn/hU8/s5CID3zhoPYnqx9CqQKpaK
    fgljAYdWNFBYHdnzAzOFQUTknd6BMFZLZ1DkY+pcYtn6iT9vXpn7SeoSanACZOip
    bYvMykCfliS3AdEly9aeWtJvA7pI01sPA0L4eknaSQ5zBCeDidDbuXCwXPMQEAde
    oRmMqAVGmUX4EuW8y3RuZbHPcvN5VnKdOOiTQa7TFI9kZMYL1qrH1ttwCyd3qTAM
    E0W6/gMusliKrZbl4BL3ug3VKo7ygnMaxSyoEYxZnx6j05pWaPhFuMY7fgcSqGiT
    gwIDAQAB
    -----END PUBLIC KEY-----
    """

    func checkoutURL(_ path: String, query: [(String, String)]? = nil) -> URL {
        Self.resolve(checkoutBaseURL, path, query)
    }

    func merchantURL(_ path: String, query: [(String, String)]? = nil) -> URL {
        Self.resolve(merchantBaseURL, path, query)
    }

    func sdkURL(_ path: String) -> URL { Self.resolve(sdkBaseURL, path, nil) }

    static func resolve(_ base: String, _ path: String, _ query: [(String, String)]?) -> URL {
        var components = URLComponents(string: base + path)!
        if let query {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return components.url!
    }
}
