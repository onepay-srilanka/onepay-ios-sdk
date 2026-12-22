import OnepayIPG
import SwiftUI

@main
struct OnepayExampleApp: App {
    @State private var dark = false

    var body: some Scene {
        WindowGroup {
            MerchantPage(dark: $dark)
                .preferredColorScheme(dark ? .dark : .light)
        }
    }
}

/// Onepay credentials and backend, from Secrets.xcconfig through Info.plist
/// (see README.md). Without `ONEPAY_ENV = production` it is the sandbox.
private enum Credentials {
    static func value(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static let appId = value("OnepayAppId")
    static let appToken = value("OnepayAppToken")
    /// The two hashes your server makes. The demo amount never changes, so one
    /// checkout hash serves every payment. A real app asks its backend for a
    /// new one per payment, and never holds the hash salt.
    static let checkoutHash = value("OnepayCheckoutHash")
    static let identityHash = value("OnepayIdentityHash")
    static let present = appId != nil && appToken != nil && checkoutHash != nil && identityHash != nil
    static let live = value("OnepayEnvironment") == "production"
}

/// What the demo order costs, x 100. With live credentials this is charged.
private let amountMinor = 10000
private let amountLabel = "LKR \(formatAmount(amountMinor))"

/// Sample merchant screen that sits behind the payment sheet.
struct MerchantPage: View {
    @Binding var dark: Bool

    // The loading delay makes the skeleton visible in the demo.
    @State private var client = FakeOnepayClient(loadDelay: 2)
    @State private var last = "No payment yet"
    @State private var sandbox = false
    @State private var outcomeSuccess = true
    @State private var cardDiscounts = false

    private var scheme: M3Scheme { dark ? .dark : .light }

    var body: some View {
        GeometryReader { geo in
            // Scrolls when a small screen leaves too little room; otherwise the
            // result and the button stay at the bottom.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    top
                    Spacer(minLength: 0)
                    bottom
                }
                .frame(minHeight: geo.size.height)
            }
        }
        .background(scheme.background.ignoresSafeArea())
        .environment(\.m3, scheme)
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 0) {
            M3Text("OneTicket.lk", size: 18, weight: .bold, color: scheme.onSurface)
            Spacer().frame(height: 18)
            VStack(alignment: .leading, spacing: 0) {
                M3Text("Nov 20, 2026, 7.30 PM", size: 12, color: Color.white.opacity(0.7))
                M3Text("Dambulla Live in Concert", size: 20, weight: .semibold, color: .white)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .bottomLeading)
            .background(
                RoundedRectangle(cornerRadius: 18).fill(LinearGradient(
                    colors: [Color(hex: 0x2B4A39), Color(hex: 0x0F2A1D)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            )
            Spacer().frame(height: 18)
            SwitchListTile(title: "Dark mode", isOn: $dark)
            SwitchListTile(
                title: Credentials.live ? "Use Onepay LIVE" : "Use Onepay sandbox",
                subtitle: !Credentials.present ? "Needs ONEPAY_* xcconfig values"
                    : Credentials.live ? "Real money is charged" : "Calls the UAT backend",
                isOn: $sandbox, enabled: Credentials.present
            )
            SwitchListTile(title: "Payment succeeds", subtitle: "Off: the bank declines", isOn: Binding(
                get: { outcomeSuccess },
                set: { outcomeSuccess = $0; client.outcomeSuccess = $0 }
            ))
            SwitchListTile(title: "Card discounts", subtitle: "Sample bank offers", isOn: Binding(
                get: { cardDiscounts },
                set: { cardDiscounts = $0; client.cardDiscounts = $0 }
            ))
        }
        .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 0) {
            M3Text("Last result: \(last)", size: 14, color: scheme.onSurface)
                .accessibilityIdentifier("lastResult")
            Spacer().frame(height: 12)
            Button(action: { Task { await pay() } }) {
                M3Text("Pay \(amountLabel)", size: 14, weight: .medium, tracking: 0.1, height: 1.43, color: scheme.onPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Capsule().fill(Color(hex: 0x11894B)))
                    .contentShape(Capsule())
            }
            .buttonStyle(M3PressStyle(shape: Capsule(), color: scheme.onPrimary))
        }
        .padding(20)
    }

    @MainActor
    private func pay() async {
        guard let presenter = topViewController() else { return }
        let request = PaymentRequest(
            merchantName: "Oneticket.lk",
            // A new reference for every attempt.
            orderId: "OT-\(Int(Date().timeIntervalSince1970 * 1000))",
            amountMinor: amountMinor,
            customer: CustomerInfo(firstName: "Nimal", lastName: "Perera", phone: "+94771234567", email: "nimal@example.com"),
            checkoutHash: sandbox ? Credentials.checkoutHash : nil
        )
        let config = OnepayConfig(
            environment: Credentials.live ? .production : .sandbox,
            appId: sandbox ? Credentials.appId : nil,
            appToken: sandbox ? Credentials.appToken : nil,
            identityHash: sandbox ? Credentials.identityHash : nil,
            // Switch on: the real Onepay backend. Otherwise the fake client.
            client: sandbox ? nil : client,
            themeMode: dark ? .dark : .light
        )
        let result = await Onepay.pay(request: request, config: config, from: presenter)
        switch result {
        case let .success(receipt): last = "Paid\nReference: \(receipt.reference)"
        case let .failure(failure): last = "Failed: \(failure.title)"
        case .cancelled: last = "Cancelled"
        }
    }

    @MainActor
    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

// MARK: Material 3 look

/// The Material 3 colours Flutter derives from the seed #11894B, so this page
/// looks like the Flutter example.
struct M3Scheme {
    let background: Color
    let onSurface: Color
    let onSurfaceVariant: Color
    let primary: Color
    let onPrimary: Color
    let surfaceContainerHighest: Color
    let outline: Color

    static let light = M3Scheme(
        background: Color(hex: 0xE9EEEA), onSurface: Color(hex: 0x181D18), onSurfaceVariant: Color(hex: 0x414941),
        primary: Color(hex: 0x2F6A43), onPrimary: .white, surfaceContainerHighest: Color(hex: 0xDFE4DC),
        outline: Color(hex: 0x717971)
    )
    static let dark = M3Scheme(
        background: Color(hex: 0x101510), onSurface: Color(hex: 0xDFE4DC), onSurfaceVariant: Color(hex: 0xC1C9BF),
        primary: Color(hex: 0x97D5A5), onPrimary: Color(hex: 0x00391B), surfaceContainerHighest: Color(hex: 0x313631),
        outline: Color(hex: 0x8B938A)
    )
}

private struct M3Key: EnvironmentKey {
    static let defaultValue = M3Scheme.light
}

extension EnvironmentValues {
    var m3: M3Scheme {
        get { self[M3Key.self] }
        set { self[M3Key.self] = newValue }
    }
}

/// System text with Material 3's letter spacing and line height
/// (bodyMedium by default: 0.25 pt, 1.43).
struct M3Text: View {
    let text: String
    var size: CGFloat
    var weight: Font.Weight = .regular
    var tracking: CGFloat = 0.25
    var height: CGFloat = 1.43
    var color: Color

    init(_ text: String, size: CGFloat, weight: Font.Weight = .regular, tracking: CGFloat = 0.25,
         height: CGFloat = 1.43, color: Color) {
        self.text = text
        self.size = size
        self.weight = weight
        self.tracking = tracking
        self.height = height
        self.color = color
    }

    var body: some View {
        let natural = UIFont.systemFont(ofSize: size).lineHeight
        let extra = height * size - natural
        Text(text)
            .font(.system(size: size, weight: weight))
            .tracking(tracking + Self.systemTracking(size))
            .foregroundColor(color)
            // Skia rounds each line to a whole point; the baseline stays put.
            .lineSpacing(max(0, (height * size).rounded() - natural))
            .padding(.top, extra / 2)
            .padding(.bottom, (height * size).rounded() - natural - extra / 2)
    }

    /// Flutter lays out the system font without the size-specific tracking
    /// iOS adds to it; this takes that tracking back out.
    static func systemTracking(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<13: return 0
        case ..<14: return 0.08
        case ..<15: return 0.15
        case ..<16: return 0.23
        case ..<17: return 0.31
        case ..<18: return 0.43
        case ..<20: return 0.45
        default: return 0.7
        }
    }
}

/// Material 3 `SwitchListTile` with no content padding: 56 pt for one line,
/// 72 pt with a subtitle; a tap anywhere toggles.
struct SwitchListTile: View {
    @Environment(\.m3) private var m3
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool
    var enabled = true

    var body: some View {
        Button(action: { isOn.toggle() }) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    M3Text(title, size: 16, tracking: 0.5, height: 1.5, color: m3.onSurface.opacity(enabled ? 1 : 0.38))
                    if let subtitle {
                        M3Text(subtitle, size: 14, color: (enabled ? m3.onSurfaceVariant : m3.onSurface.opacity(0.38)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                M3Switch(isOn: isOn, enabled: enabled)
            }
            .frame(minHeight: subtitle == nil ? 56 : 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainNoDim())
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// Material 3 switch: 52 x 32 track, a 16 pt thumb off and 24 pt on.
struct M3Switch: View {
    @Environment(\.m3) private var m3
    let isOn: Bool
    let enabled: Bool

    var body: some View {
        let track = isOn ? m3.primary : m3.surfaceContainerHighest
        let thumb = isOn ? m3.onPrimary : m3.outline
        ZStack {
            Capsule().fill(enabled ? track : (isOn ? m3.onSurface.opacity(0.12) : m3.surfaceContainerHighest.opacity(0.12)))
            if !isOn {
                Capsule().strokeBorder(enabled ? m3.outline : m3.onSurface.opacity(0.12), lineWidth: 2)
            }
            Circle()
                .fill(enabled ? thumb : m3.onSurface.opacity(0.38))
                .frame(width: isOn ? 24 : 16, height: isOn ? 24 : 16)
                .offset(x: isOn ? 10 : -10)
        }
        .frame(width: 52, height: 32)
        .animation(.easeOut(duration: 0.2), value: isOn)
        .padding(.horizontal, 4)
    }
}

/// A plain button that leaves its colours alone when disabled.
struct PlainNoDim: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// The ink highlight of a Material button while pressed.
struct M3PressStyle<S: Shape>: ButtonStyle {
    let shape: S
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(shape.fill(color.opacity(configuration.isPressed ? 0.1 : 0)))
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}
