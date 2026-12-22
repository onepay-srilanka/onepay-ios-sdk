# Onepay IPG for iOS

A ready-made payment sheet for native iOS apps (UIKit or SwiftUI) using
**Onepay Internet Payment Gateway Sri Lanka**. One call opens a bottom sheet
that takes the customer from choosing a payment method to a receipt.

It is the native counterpart of the Flutter plugin
[`onepay_ipg`](https://pub.dev/packages/onepay_ipg). Both talk to the same
backend, work the same way and look the same.

## Features

- **Cards**: a built-in card form with brand detection, or the gateway's
  hosted card page, depending on what is enabled for your merchant account.
- **3-D Secure**: the bank's verification page opens inside the sheet.
- **Wallets**: FriMi and Qplus, approved in the customer's wallet app.
- **Card discounts**: eligible bank offers are shown and applied automatically.
- **Verified results**: the outcome is always confirmed with Onepay, never
  taken from a page redirect.
- **Light and dark mode**, Dynamic Type, VoiceOver, Reduce Motion, custom
  colours and a bundled font.
- **No third-party dependencies**: URLSession, Security.framework, WebKit.
- **Offline testing** with `FakeOnepayClient` for demos, previews and UI tests.

## Requirements

| | Minimum |
| --- | --- |
| iOS | 15.0 |
| Xcode | 15 (Swift 5.9) |

You also need a merchant **app id**, **app token** and **hash salt** from
Onepay, and your app's **bundle identifier** registered with Onepay. The hash
salt stays on **your server**: it makes the two hashes the app sends.

## Installation

### Swift Package Manager

In Xcode: **File → Add Package Dependencies…** and enter
`https://github.com/onepay-srilanka/onepay-ios-sdk`. Or in `Package.swift`:

```swift
.package(url: "https://github.com/onepay-srilanka/onepay-ios-sdk", from: "1.0.0")
// target dependency:
.product(name: "OnepayIPG", package: "onepay-ios-sdk")
```

### CocoaPods

The pods are installed from this repository, not from CocoaPods trunk, so add
both lines to your `Podfile`:

```ruby
pod 'OnepayIPGCore', :git => 'https://github.com/onepay-srilanka/onepay-ios-sdk.git', :tag => '1.0.0'
pod 'OnepayIPG', :git => 'https://github.com/onepay-srilanka/onepay-ios-sdk.git', :tag => '1.0.0'
```

No Info.plist entries, entitlements or font registration are needed.

## Register your app

Onepay only creates payments for apps it knows. Before your first payment,
email Onepay your merchant **app id** and your app's **bundle identifier**
(Xcode → target → General → Bundle Identifier) for each environment you use.
Every variant you ship or test (for example `.debug` or `.staging` suffixes)
needs its own entry and its own identity hash.

## Quick start

### UIKit (async/await)

```swift
import OnepayIPG

let result = await Onepay.pay(
    request: PaymentRequest(
        merchantName: "My Store",
        orderId: "ORDER-0000123",
        amountMinor: 202010, // LKR 2,020.10
        customer: CustomerInfo(firstName: "John", lastName: "Doe",
                               phone: "+94771234567", email: "john@example.com"),
        checkoutHash: checkoutHashFromYourServer // per payment, with the amount
    ),
    config: OnepayConfig(
        environment: .sandbox, // .production for live payments
        appId: appId,
        appToken: appToken,
        identityHash: identityHashFromYourServer
    ),
    from: self // the presenting UIViewController
)

switch result {
case .success(let receipt):
    // Paid. Confirm the order on your backend.
    print(receipt.reference)
case .failure(let failure):
    // Declined, failed, not confirmed or the session ended.
    print(failure.code ?? "", failure.message)
case .cancelled:
    // The customer closed the sheet before paying.
    break
}
```

With a completion handler instead: `Onepay.present(request:config:from:completion:)`.

### SwiftUI

```swift
struct CheckoutView: View {
    @State private var paying = false

    var body: some View {
        Button("Pay LKR 2,020.10") { paying = true }
            .onepayPaymentSheet(isPresented: $paying, request: request, config: config) { result in
                // same PaymentResult as above
            }
    }
}
```

> **Keep your credentials out of source control** (use an `.xcconfig` that is
> not committed, or fetch them from your backend). Never put the hash salt in
> the app. Anything built into an app can be extracted from it, so **always
> confirm the payment and its amount on your own backend** (with Onepay's
> transaction status API) before fulfilling an order. Never trust the result
> the app reports on its own.

## Payment session

Each payment runs in a session that starts when the sheet creates the payment.

- A session lasts **30 minutes**.
- In its **last minute** the sheet shows "Your payment session ends in 0:59".
- When it ends, the sheet **closes by itself** with `.failure` whose `code` is
  `session_expired`.
- A payment already under way (bank verification, a wallet approval, a charge
  being confirmed) is never cut off.

## Payment request

`amountMinor` is an integer in the currency's minor unit (amount × 100). If
your price is a decimal, use `PaymentRequest(merchantName:orderId:amount:customer:)`
with a `Decimal`, which rounds safely.

| Field | Rule |
| --- | --- |
| `currency` | `LKR`, `USD`, `AUD`, `JPY`, `EUR`, `GBP`, `SGD`, `INR`, `CAD` or `CHF` |
| `amountMinor` | LKR 100.00 minimum (1.00 for other currencies), 99,999,999.99 maximum |
| `orderId` | 10 to 21 characters |
| `customer` | first name, last name and phone required; valid email |
| `checkoutHash` | Required with Onepay. 64 hex characters, made on your server |

Invalid requests fail an `assert` in debug builds and are rejected again
before any network call in release builds. Call `request.validate()` to get
the list of problems yourself.

## Payment result

| Result | Meaning |
| --- | --- |
| `.success(PaymentReceipt)` | Payment confirmed by Onepay (`reference`, `amountMinor`, `discountMinor`, …) |
| `.failure(PaymentFailure)` | Declined, failed or not confirmed (`code`, `title`, `message`) |
| `.cancelled` | Closed before paying |

Branch on the case and on `PaymentFailure.code`, never on message text.
`code == "unconfirmed"` means Onepay had not confirmed the payment in time:
**check your backend before asking the customer to pay again.**

## Configuration

| `OnepayConfig` option | Default | Description |
| --- | --- | --- |
| `environment` | `.sandbox` | `.sandbox` or `.production` |
| `appId`, `appToken` | — | Issued by Onepay |
| `identityHash` | — | Made on your server from your bundle id |
| `themeMode` | `.system` | `.system`, `.light` or `.dark` |
| `theme` | built-in | `OnepayTheme` to override colours |
| `walletApprovalTimeout` | 120 s | Time to approve in the wallet app |
| `successAutoCloseDelay` | 4 s | `nil` keeps the success screen open |
| `failureAutoCloseDelay` | 6 s | `nil` keeps the failure screen open |
| `debugLogs` | debug builds | Logs to the unified log (`lk.onepay.ipg`), secrets redacted |
| `client` | HTTP client | Replace the backend, e.g. with `FakeOnepayClient` |
| `onSaveReceipt` | — | Shows "Save receipt" on the success screen |

## Security and privacy

- Card details are encrypted on the device (RSA-OAEP) before they leave the
  sheet; the card number and CVV are never logged, never stored, and are
  cleared when the sheet closes. The card form is hidden from the app
  switcher snapshot.
- Bank and card pages run in a non-persistent web view: nothing they store
  survives the payment. Only https pages are loaded.
- Network calls use an ephemeral `URLSession` with no cookies or cache, and
  App Transport Security defaults.
- The SDK ships a privacy manifest (`PrivacyInfo.xcprivacy`) that declares the
  payment, name, email and phone data it sends to Onepay to process the
  payment. No tracking.

## Testing

Use `.sandbox` with your sandbox credentials while integrating. To run the
whole flow without a network connection:

```swift
OnepayConfig(client: FakeOnepayClient())
OnepayConfig(client: FakeOnepayClient(cardDiscounts: true))  // with offers
OnepayConfig(client: FakeOnepayClient(sessionLifetime: 120)) // short session
```

## Example

A runnable demo app is in [`Example/`](Example/): open
`Example/OnepayExample.xcodeproj` and run. It uses the fake client unless you
add sandbox values to `Example/Secrets.xcconfig` (see
`Secrets.example.xcconfig`).

## Limitations

- FriMi is available in production only.
- Apple Pay is not supported yet.

## License

Released under the [MIT License](LICENSE). The bundled Hanken Grotesk font is
licensed under the SIL Open Font License 1.1
(`Sources/OnepayIPG/Resources/Fonts/OFL.txt`).
