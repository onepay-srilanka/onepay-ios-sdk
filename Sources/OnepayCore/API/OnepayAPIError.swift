import Foundation

/// Thrown by the API client for transport and protocol failures. Business
/// outcomes (declines) are never thrown; see ``OnepayClient``.
public struct OnepayAPIError: Error, Sendable, CustomStringConvertible {
    /// Why a Onepay API call failed.
    public enum Kind: String, Sendable {
        /// No connection or the host could not be reached.
        case network
        /// The server did not answer in time.
        case timeout
        /// Credentials were rejected (HTTP 401/403).
        case unauthorized
        /// The server failed (HTTP 5xx) or returned an error status.
        case server
        /// The response was not in the expected shape.
        case invalid
        /// The SDK is not configured for what was asked, or Onepay rejected
        /// the request as invalid (HTTP 400). Retrying cannot fix it.
        case configuration
    }

    public let kind: Kind

    /// Developer-facing detail. Never contains credentials.
    public let message: String

    /// HTTP status of the response, when the server answered at all.
    public let httpStatus: Int?

    /// `status` field of the error body (e.g. 1003), when there was one.
    public let backendStatus: Int?

    /// `message` field of the error body (e.g. `card_payment_initiate_failed`).
    public let backendMessage: String?

    public init(
        _ kind: Kind,
        _ message: String,
        httpStatus: Int? = nil,
        backendStatus: Int? = nil,
        backendMessage: String? = nil
    ) {
        self.kind = kind
        self.message = message
        self.httpStatus = httpStatus
        self.backendStatus = backendStatus
        self.backendMessage = backendMessage
    }

    /// Short sentence safe to show the customer.
    public var userMessage: String {
        switch kind {
        case .network:
            return "Check your internet connection and try again."
        case .timeout:
            return "The payment service is taking too long to respond."
        case .unauthorized, .configuration:
            return "This payment cannot be started right now. Please contact the merchant."
        case .server, .invalid:
            return "The payment service is unavailable. Please try again shortly."
        }
    }

    public var description: String { "OnepayAPIError(\(kind.rawValue): \(message))" }
}
