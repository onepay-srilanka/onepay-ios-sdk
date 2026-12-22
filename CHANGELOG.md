# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org).

## [1.0.0] - 2026-12-22

### Added

- Payment sheet for UIKit (`Onepay.pay`, `Onepay.present`) and SwiftUI
  (`.onepayPaymentSheet`), at parity with the Flutter plugin `onepay_ipg` 1.2.0.
- Card form with 3-D Secure, hosted card page, split Visa/Mastercard and Amex
  rows, FriMi and Qplus wallets, and bank card discounts.
- Payment session warning and automatic close.
- Light and dark themes, Dynamic Type, VoiceOver and Reduce Motion support.
- `FakeOnepayClient` for offline demos and tests.
- Swift Package Manager and CocoaPods distribution, privacy manifest.
