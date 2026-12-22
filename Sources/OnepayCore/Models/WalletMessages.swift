import Foundation

/// What the customer reads when a wallet payment goes wrong. Card wording
/// ("your bank", "check your card") never fits here: the customer acts in the
/// wallet app.
public enum WalletMessages {
    /// Failure code when the customer (or the wallet) refused the payment.
    public static let failedCode = "wallet_failed"
    /// Failure code when the wallet itself reported that the request expired.
    public static let timedOutCode = "wallet_timed_out"

    // MARK: On the phone number screen

    public static func checkNumber(_ w: WalletProvider) -> WalletRequestResult {
        .rejected(
            title: "Check your mobile number",
            message: "We couldn't send the request to this number. Enter the mobile number registered with \(w.name)."
        )
    }

    public static func notRegistered(_ w: WalletProvider) -> WalletRequestResult {
        .rejected(
            title: "Number not active on \(w.name)",
            message: "Use a number registered with \(w.name), or go back and choose another way to pay."
        )
    }

    public static func serviceDown(_ w: WalletProvider) -> WalletRequestResult {
        .rejected(
            title: "\(w.name) is unavailable right now",
            message: "Please try again in a moment, or go back and choose another way to pay."
        )
    }

    /// Another try cannot help: the wallet is not set up here or does not
    /// know the payment.
    public static func notAvailable(_ w: WalletProvider) -> WalletRequestResult {
        .rejected(
            title: "\(w.name) can't be used here",
            message: "This payment can't be made with \(w.name). Go back and choose another way to pay."
        )
    }

    /// For a request that ended in an error.
    public static func forError(_ e: Error, _ w: WalletProvider) -> WalletRequestResult {
        switch (e as? OnepayAPIError)?.kind {
        case .network?:
            return .rejected(title: "No connection", message: "Check your internet connection and try again.")
        case .unauthorized?, .configuration?:
            return notAvailable(w)
        default:
            return serviceDown(w)
        }
    }

    // MARK: On the failed screen

    public static func failed(_ w: WalletProvider) -> Declined {
        Declined(
            title: "\(w.name) payment not completed",
            message: "The request was declined, or \(w.name) couldn't complete it. Check your balance and "
                + "limits in the \(w.name) app before you try again.",
            code: failedCode
        )
    }

    public static func timedOut(_ w: WalletProvider) -> Declined {
        Declined(
            title: "\(w.name) request timed out",
            message: "\(w.name) didn't complete the request in time. If it is still showing in the app, please decline it.",
            code: timedOutCode
        )
    }

    /// The time to approve ran out, or the result could not be read. The
    /// request may still be open in the app, so this never says no money was
    /// taken.
    public static func unconfirmedTitle(_ w: WalletProvider) -> String { "No answer from \(w.name) yet" }

    public static func unconfirmedMessage(_ w: WalletProvider) -> String {
        "If the request is still open in the \(w.name) app, please decline it. If you already approved it, "
            + "do not pay again: check with the merchant first."
    }
}
