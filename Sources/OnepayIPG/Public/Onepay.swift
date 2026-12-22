import SwiftUI
import UIKit

/// Entry point of the SDK.
///
/// ```swift
/// let result = await Onepay.pay(
///     request: PaymentRequest(
///         merchantName: "My Store",
///         orderId: "ORDER-0000123",
///         amountMinor: 202010, // LKR 2,020.10
///         customer: CustomerInfo(firstName: "John", lastName: "Doe",
///                                phone: "+94771234567", email: "john@example.com"),
///         checkoutHash: hashFromYourServer
///     ),
///     config: OnepayConfig(environment: .sandbox, appId: appId,
///                          appToken: appToken, identityHash: identityHash),
///     from: self
/// )
/// switch result {
/// case .success(let receipt): // Paid. Confirm the order on your backend.
/// case .failure(let failure): // Declined, failed, not confirmed or the session ended.
/// case .cancelled:            // Closed before paying.
/// }
/// ```
public enum Onepay {
    /// Shows the payment sheet over `presenter` and returns the outcome once
    /// the customer closes it.
    @MainActor
    public static func pay(request: PaymentRequest, config: OnepayConfig, from presenter: UIViewController) async -> PaymentResult {
        await withCheckedContinuation { continuation in
            present(request: request, config: config, from: presenter) { continuation.resume(returning: $0) }
        }
    }

    /// Shows the payment sheet over `presenter` and calls `completion` once,
    /// on the main thread, when the customer closes it.
    @MainActor
    public static func present(
        request: PaymentRequest,
        config: OnepayConfig,
        from presenter: UIViewController,
        completion: @escaping @MainActor (PaymentResult) -> Void
    ) {
        let problems = request.validate()
        assert(problems.isEmpty, "Invalid PaymentRequest: \(problems.joined(separator: " "))")
        let client: OnepayClient
        do {
            client = try config.makeClient()
        } catch {
            assertionFailure("OnepayConfig: \(error)")
            client = MisconfiguredClient(error: error as? OnepayAPIError ?? OnepayAPIError(.configuration, "\(error)"))
        }
        let controller = PaymentController(request: request, client: client, settings: config.settings)
        let host = SheetHostingController(controller: controller, config: config, completion: completion)
        // Present on top of whatever the presenter is already showing.
        var top = presenter
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        top.present(host, animated: false)
    }

    /// The topmost view controller of the app's key window, to present from
    /// SwiftUI.
    @MainActor
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

extension View {
    /// Shows the Onepay payment sheet while `isPresented` is true and calls
    /// `onCompletion` with the outcome when the customer closes it.
    ///
    /// ```swift
    /// Button("Pay") { paying = true }
    ///     .onepayPaymentSheet(isPresented: $paying, request: request, config: config) { result in
    ///         ...
    ///     }
    /// ```
    public func onepayPaymentSheet(
        isPresented: Binding<Bool>,
        request: PaymentRequest,
        config: OnepayConfig,
        onCompletion: @escaping @MainActor (PaymentResult) -> Void
    ) -> some View {
        modifier(PaymentSheetModifier(isPresented: isPresented, request: request, config: config, onCompletion: onCompletion))
    }
}

private struct PaymentSheetModifier: ViewModifier {
    @Binding var isPresented: Bool
    let request: PaymentRequest
    let config: OnepayConfig
    let onCompletion: @MainActor (PaymentResult) -> Void
    @State private var showing = false

    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { presented in
            guard presented, !showing, let top = Onepay.topViewController() else { return }
            showing = true
            Onepay.present(request: request, config: config, from: top) { result in
                showing = false
                isPresented = false
                onCompletion(result)
            }
        }
    }
}
