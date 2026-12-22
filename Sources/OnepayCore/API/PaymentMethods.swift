import Foundation

/// How the "Debit or credit card" row is paid.
public enum CardFlow: Sendable {
    /// The sheet's own card form (MPGS: `MASTERCARD`, `NTB-AMEX`).
    case own
    /// The card page is requested from the provider and shown in a web view
    /// (`PAYCORP`).
    case hosted
}

/// What the sheet shows for one checkout, derived from the provider keys the
/// backend enabled for the merchant. Keys the SDK does not know (e.g.
/// `KOKOPAY`, `GPAY-*`) are ignored.
public struct PaymentMethods: Sendable, Equatable {
    /// Nil when no card provider is enabled (the card row is hidden).
    public let cardFlow: CardFlow?
    /// Two card rows: Visa and Mastercard on the hosted page (`PAYCORP`),
    /// every other card on the sheet's own form (`NTB-AMEX`).
    public let splitCard: Bool
    /// Wallet tiles to show, in the order of the configured wallets.
    public let wallets: [WalletProvider]
    /// Own-form gateways the merchant has, each with the `provider_keys` id
    /// the card service wants as `provider_id`.
    public let ownCardProviders: [String: Int]

    public init(cardFlow: CardFlow?, wallets: [WalletProvider], ownCardProviders: [String: Int] = [:], splitCard: Bool = false) {
        self.cardFlow = cardFlow
        self.wallets = wallets
        self.ownCardProviders = ownCardProviders
        self.splitCard = splitCard
    }

    public func acceptsCardGateway(_ gatewayType: String) -> Bool { ownCardProviders[gatewayType] != nil }
    public func providerId(for gatewayType: String) -> Int? { ownCardProviders[gatewayType] }
    public var isEmpty: Bool { cardFlow == nil && wallets.isEmpty }

    public static let ownCardKeys = ["MASTERCARD", "NTB-AMEX"]
    /// `PAYCROP` is accepted as a spelling variant.
    public static let hostedCardKeys = ["PAYCORP", "PAYCROP"]

    /// Matches `keys` against what the SDK supports. Only the
    /// `supportedWallets` the backend enabled show.
    public static func resolve(_ keys: [ProviderKey], supportedWallets: [WalletProvider]) -> PaymentMethods {
        let names = Set(keys.map(\.normalized))
        func anyContains(_ needles: [String]) -> Bool {
            names.contains { n in needles.contains { n.contains($0) } }
        }
        let card: CardFlow? = anyContains(ownCardKeys) ? .own : anyContains(hostedCardKeys) ? .hosted : nil
        // With MASTERCARD the own form takes Visa and Mastercard itself.
        let split = anyContains(hostedCardKeys) && anyContains(["NTB-AMEX"]) && !anyContains(["MASTERCARD"])
        var providers: [String: Int] = [:]
        for g in ownCardKeys {
            for k in keys where k.normalized.contains(g) { providers[g] = k.id }
        }
        return PaymentMethods(
            cardFlow: card,
            wallets: supportedWallets.filter { names.contains($0.providerKey.uppercased()) },
            ownCardProviders: providers,
            splitCard: split
        )
    }
}

/// Which MPGS gateway handles a card, and the labels the card service expects.
/// Visa and Mastercard go to `MASTERCARD`; every other card to `NTB-AMEX`.
public struct CardRoute: Sendable, Equatable {
    /// `MASTERCARD` or `NTB-AMEX`; also the provider key the merchant needs.
    public let gatewayType: String
    /// `MASTERCARD` or `NTB`.
    public let cardType: String
    /// `Visa`, `MasterCard` or `Amex`.
    public let cardBrand: String

    public static func forBrand(_ brand: CardBrand?) -> CardRoute {
        switch brand {
        case .visa?: return CardRoute(gatewayType: "MASTERCARD", cardType: "MASTERCARD", cardBrand: "Visa")
        case .mastercard?: return CardRoute(gatewayType: "MASTERCARD", cardType: "MASTERCARD", cardBrand: "MasterCard")
        default: return CardRoute(gatewayType: "NTB-AMEX", cardType: "NTB", cardBrand: "Amex")
        }
    }

    public static func forNumber(_ number: String) -> CardRoute { forBrand(CardBrand.detect(number)) }
}
