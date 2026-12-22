import OnepayCore
import SwiftUI

// MARK: Shapes

/// A rectangle with its own radius per corner. Insettable, so borders are
/// drawn inside the bounds like Flutter's `Border.all`.
struct RoundedCorners: InsettableShape {
    var topLeading: CGFloat = 0
    var topTrailing: CGFloat = 0
    var bottomLeading: CGFloat = 0
    var bottomTrailing: CGFloat = 0
    var inset: CGFloat = 0

    init(_ r: CGFloat) { topLeading = r; topTrailing = r; bottomLeading = r; bottomTrailing = r }
    init(top: CGFloat = 0, bottom: CGFloat = 0) {
        topLeading = top; topTrailing = top; bottomLeading = bottom; bottomTrailing = bottom
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        func c(_ v: CGFloat) -> CGFloat { max(0, min(v - inset, min(r.width, r.height) / 2)) }
        let tl = c(topLeading), tr = c(topTrailing), bl = c(bottomLeading), br = c(bottomTrailing)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - tr, y: r.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        p.addArc(center: CGPoint(x: r.maxX - br, y: r.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + bl, y: r.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
        p.addArc(center: CGPoint(x: r.minX + tl, y: r.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> RoundedCorners {
        var s = self
        s.inset += amount
        return s
    }
}

extension View {
    /// Flutter's `BoxDecoration(color:, borderRadius:, border: Border.all)`.
    func box(_ fill: Color, radius: CGFloat, border: Color? = nil, width: CGFloat = 1) -> some View {
        boxShape(fill, RoundedCorners(radius), border: border, width: width)
    }

    func boxShape(_ fill: Color, _ shape: RoundedCorners, border: Color? = nil, width: CGFloat = 1) -> some View {
        background(shape.fill(fill))
            .overlay(Group { if let border { shape.strokeBorder(border, lineWidth: width) } })
            .clipShape(shape)
    }
}

// MARK: Buttons

/// Primary green button (54 high, radius 16). Disabled: 45% opacity.
struct PayButton: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    var leading: OnepayGlyph?
    let action: (() -> Void)?

    var body: some View {
        Button(action: { action?() }) {
            HStack(spacing: 8) {
                if let leading { GlyphView(leading, color: .white) }
                Text(label).onepay(17, 600, color: .white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 16).fill(t.green))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .disabled(action == nil)
        // One layer, as Flutter's Opacity: the label stays white over the
        // faded green instead of fading over it.
        .compositingGroup()
        .opacity(action == nil ? 0.45 : 1)
        .animation(reduceMotion ? nil : .linear(duration: OnepayMotion.fade), value: action == nil)
        .accessibilityLabel(label)
    }
}

/// Bordered secondary button (row background, 1 pt line).
struct OutlineButton: View {
    @Environment(\.onepayTheme) private var t
    let label: String
    var height: CGFloat = 48
    var radius: CGFloat = 14
    var fontSize: CGFloat = 15
    var leading: OnepayGlyph?
    let action: (() -> Void)?

    var body: some View {
        Button(action: { action?() }) {
            HStack(spacing: 8) {
                if let leading { GlyphView(leading, color: t.ink) }
                Text(label).onepay(fontSize, 600, color: t.ink)
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .box(t.row, radius: radius, border: t.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .disabled(action == nil)
        .accessibilityLabel(label)
    }
}

/// Text-only button (Cancel, Use a different method), 44 high.
struct TextAction: View {
    @Environment(\.onepayTheme) private var t
    let label: String
    var size: CGFloat = 14
    var color: Color?
    var height: CGFloat = 44
    let action: (() -> Void)?

    var body: some View {
        Button(action: { action?() }) {
            Text(label).onepay(size, 600, color: color ?? t.ink2)
                .frame(height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .disabled(action == nil)
        .accessibilityLabel(label)
    }
}

/// Round 32 pt button in the sheet header (close / back), 44 pt touch target.
struct CircleIconButton: View {
    @Environment(\.onepayTheme) private var t
    let glyph: OnepayGlyph
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlyphView(glyph, color: t.ink2)
                .frame(width: 32, height: 32)
                .background(Circle().fill(t.line2))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(label)
    }
}

// MARK: Amount chip

/// Merchant + amount card pinned through the journey.
///
/// Full (methods screen): merchant and order on top, a divider, then
/// "Total to pay" with the currency and an amount whose size steps down as the
/// number gets longer. Compact (later steps): merchant with the amount below.
struct AmountChip: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let request: PaymentRequest
    let compact: Bool
    let amountMinor: Int
    let fullAmountMinor: Int
    let discountPercent: String?

    /// The padding lags behind `compact`: it animates while the content swaps
    /// at once, as on the canvas.
    @State private var compactPadding: Bool?

    /// 30 pt up to 8 digits, 26 up to 10, 22 beyond, so large amounts stay
    /// on one line.
    static func amountFontSize(_ number: String) -> CGFloat {
        let digits = number.filter(\.isNumber).count
        return digits <= 8 ? 30 : (digits <= 10 ? 26 : 22)
    }

    var body: some View {
        let number = formatAmount(amountMinor)
        let label = "\(request.currency) \(number)"
        let percent = compact ? discountPercent : nil
        let padded = compactPadding ?? compact
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(request.initials).onepay(15, 700, color: t.chipIconFg)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 12).fill(t.chipIconBg))
                Spacer().frame(width: 12)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Paying \(request.merchantName)").onepay(13, color: t.chipSub, height: 1.25)
                        .lineLimit(1)
                    if compact {
                        HStack(spacing: 8) {
                            RollingAmount(amountMinor: amountMinor, currency: request.currency, size: 17, weight: 600,
                                          tracking: -0.01, color: t.chipText, height: 1.25)
                            if percent != nil {
                                StrikeText(text: formatAmount(fullAmountMinor), size: 13, color: t.chipSub, height: 1.25)
                            }
                        }
                    } else {
                        Text("Order \(request.orderId)").onepay(12, color: t.chipSub, height: 1.25)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let percent {
                    Spacer().frame(width: 12)
                    DiscountBadge(text: "\(percent)% off")
                }
            }
            if !compact {
                Rectangle().fill(Color.white.opacity(0x1F / 255)).frame(height: 1).padding(.vertical, 12)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Total to pay").onepay(13, color: t.chipSub)
                    (Text("\(request.currency) ").onepayFont(15, 500).foregroundColor(t.chipSub)
                        + Text(number).onepayFont(Self.amountFontSize(number), 600, tracking: -0.02).foregroundColor(t.chipText))
                        .lineLimit(1)
                        .lineHeight(1.05, size: Self.amountFontSize(number))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(padded ? EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
                        : EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
        .background(RoundedRectangle(cornerRadius: 18).fill(t.pine))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(percent.map {
            "Paying \(request.merchantName), \(label), \($0)% off \(formatMoney(fullAmountMinor, currency: request.currency))"
        } ?? "Paying \(request.merchantName), \(label)")
        .entrance(OnepayMotion.chipIn, delay: OnepayMotion.chipDelay, dy: 10, fromScale: 0.98)
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 0, trailing: 16))
        .onChange(of: compact) { new in
            if reduceMotion { compactPadding = new; return }
            withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: OnepayMotion.chipPadding)) { compactPadding = new }
        }
    }
}

/// Pill on pine ("15% off", "You saved LKR 303.00") that scales in last.
struct DiscountBadge: View {
    @Environment(\.onepayTheme) private var t
    let text: String

    var body: some View {
        Text(text).onepay(13, 600, color: t.chipIconFg)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 13).fill(t.chipIconBg))
            .brandIn(delay: OnepayMotion.badgeDelay)
    }
}

// MARK: Card brands

/// A card network's logo, `height` tall. Bare marks (Visa, Mastercard, Amex)
/// sit on a small white tile so they stay legible in dark mode; Discover and
/// Diners Club already ship as filled artwork.
struct BrandMark: View {
    @Environment(\.onepayTheme) private var t
    let brand: CardBrand
    var height: CGFloat = 20

    private var framed: Bool {
        switch brand {
        case .visa, .amex, .mastercard: return true
        case .diners, .discover: return false
        }
    }

    var body: some View {
        let image = Image("card-\(brand.rawValue)", bundle: .onepay).resizable().scaledToFit()
        Group {
            if framed {
                let width = height * 46 / 30
                image
                    .frame(width: width * 36 / 46, height: height * 2 / 3)
                    .frame(width: width, height: height)
                    .box(.white, radius: height / 6, border: t.line)
            } else {
                image.frame(height: height)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The card network shown after the first digit, scaling in.
struct BrandBadge: View {
    let brand: CardBrand

    var body: some View {
        BrandMark(brand: brand, height: 30)
            .brandIn()
            .accessibilityElement()
            .accessibilityLabel(brand.label)
            .accessibilityAddTraits(.isImage)
    }
}

// MARK: Rows and tiles

/// The 66 pt "Debit or credit card" row.
struct MethodRow: View {
    @Environment(\.onepayTheme) private var t
    let title: String
    let brands: [CardBrand]
    var attachedBelow = false
    let action: () -> Void

    var body: some View {
        let shape = attachedBelow ? RoundedCorners(top: 16) : RoundedCorners(16)
        Button(action: action) {
            HStack(spacing: 0) {
                GlyphView(.card, color: t.green)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 12).fill(t.mint))
                Spacer().frame(width: 14)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).onepay(16, 600, color: t.ink)
                    HStack(spacing: 4) { ForEach(brands, id: \.self) { BrandMark(brand: $0, height: 20) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GlyphView(.chevron, color: t.ink3)
            }
            .padding(.horizontal, 17).padding(.vertical, 9)
            .frame(minHeight: 66)
            .boxShape(t.row, shape, border: t.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(brands.map(\.label).joined(separator: ", "))")
        .accessibilityAddTraits(.isButton)
    }
}

/// Square wallet mark: the supplied logo or the letter placeholder.
struct WalletMark: View {
    let wallet: WalletProvider
    var size: CGFloat = 28
    var radius: CGFloat = 9
    var fontSize: CGFloat = 13

    var body: some View {
        Group {
            if let image = Self.logo(wallet) {
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFill()
            } else {
                Text(wallet.mark).onepay(fontSize, 700, color: Color(hex: wallet.foreground))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hex: wallet.background))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .accessibilityHidden(true)
    }

    static func logo(_ wallet: WalletProvider) -> UIImage? {
        guard let name = wallet.logoAsset else { return nil }
        return UIImage(named: name, in: .onepay, with: nil) ?? UIImage(named: name)
    }
}

/// 84 pt wallet tile in the 3-up grid.
struct WalletTile: View {
    @Environment(\.onepayTheme) private var t
    let wallet: WalletProvider
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                WalletMark(wallet: wallet, size: 28, radius: 9, fontSize: 13)
                Spacer(minLength: 0)
                Text(wallet.name).onepay(14, 600, color: t.ink).lineLimit(1)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 84)
            .box(t.row, radius: 16, border: t.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityLabel("Pay with \(wallet.name)")
    }
}

// MARK: Card form

/// One bordered group: card number / (expiry | cvv) / name, 54 high rows.
struct CardFieldGroup: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController
    @Binding var focus: CardField?

    /// Laid out like Flutter's bordered `Container`s: the group pads its
    /// content by its 1 pt border, and each row draws its divider inside its
    /// own 54 pt.
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                field(.number, placeholder: "Card number", text: $c.cardNumber, format: formatCardNumber,
                      keyboard: .numberPad, content: .creditCardNumber, label: "Card number", tracking: 0.04)
                if let brand = c.brand { BrandBadge(brand: brand) }
            }
            .modifier(FieldRow(height: 53))
            divider
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    field(.expiry, placeholder: "MM / YY", text: $c.expiry, format: formatExpiry,
                          keyboard: .numberPad, content: nil, label: "Expiry date")
                        .modifier(FieldRow(height: 54))
                    Rectangle().fill(t.line).frame(width: 1, height: 54)
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: 8) {
                    field(.cvv, placeholder: "CVV", text: $c.cvv, format: { String(digitsOnly($0).prefix(4)) },
                          keyboard: .numberPad, content: .oneTimeCode, label: "Security code", secure: true)
                    GlyphView(.cvv, color: t.ink3)
                }
                .modifier(FieldRow(height: 54))
                .frame(maxWidth: .infinity)
            }
            divider
            field(.name, placeholder: "Name on card", text: $c.holderName, format: { $0 },
                  keyboard: .default, content: .name, label: "Name on card", capitalization: .words, returnKey: .done)
                .modifier(FieldRow(height: 53))
        }
        .padding(1)
        .box(t.row, radius: 16, border: t.line)
    }

    private var divider: some View { Rectangle().fill(t.line).frame(height: 1) }

    private func field(
        _ which: CardField, placeholder: String, text: Binding<String>, format: @escaping (String) -> String,
        keyboard: UIKeyboardType, content: UITextContentType?, label: String, tracking: CGFloat = 0,
        secure: Bool = false, capitalization: UITextAutocapitalizationType = .none, returnKey: UIReturnKeyType = .next
    ) -> some View {
        FormattedTextField(
            placeholder: placeholder, text: text,
            isFocused: Binding(get: { focus == which }, set: { on in
                if on { focus = which } else if focus == which { focus = nil }
            }),
            format: format, keyboardType: keyboard, contentType: content, isSecure: secure,
            capitalization: capitalization, returnKey: returnKey, tracking: tracking,
            accessibilityLabel: label,
            onReturn: { focus = which.next }
        )
    }
}

enum CardField {
    case number, expiry, cvv, name
    var next: CardField? {
        switch self {
        case .number: return .expiry
        case .expiry: return .cvv
        case .cvv: return .name
        case .name: return nil
        }
    }
}

private struct FieldRow: ViewModifier {
    var height: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
    }
}

/// Phone field with the +94 prefix (wallet screen).
struct PhoneField: View {
    @Environment(\.onepayTheme) private var t
    @Binding var text: String
    var enabled = true
    @State private var focused = false

    var body: some View {
        HStack(spacing: 0) {
            // Flutter's bordered Container: 10 pt padding plus the 1 pt
            // border, and the divider only as tall as the text.
            Text("+94").onepay(17, color: t.ink2)
                .padding(.trailing, 11)
                .overlay(Rectangle().fill(t.line).frame(width: 1), alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
            Spacer().frame(width: 10)
            FormattedTextField(placeholder: "7X XXX XXXX", text: $text, isFocused: $focused,
                               format: formatPhone, keyboardType: .phonePad, contentType: .telephoneNumber,
                               tracking: 0.04, accessibilityLabel: "Mobile number registered with the wallet",
                               isEnabled: enabled)
        }
        .padding(.horizontal, 15)
        .frame(height: 56)
        .box(t.row, radius: 16, border: t.line)
    }
}

/// "Save this card with Onepay" switch row.
struct SaveCardToggle: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isOn: Bool

    var body: some View {
        Button(action: { isOn.toggle() }) {
            HStack(spacing: 12) {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    RoundedRectangle(cornerRadius: 13).fill(isOn ? t.green : t.toggleOff)
                    Circle().fill(Color.white)
                        .frame(width: 20, height: 20)
                        .shadow(color: Color.black.opacity(0x40 / 255), radius: 1.5, x: 0, y: 1)
                        .padding(.horizontal, 3)
                }
                .frame(width: 44, height: 26)
                .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: OnepayMotion.toggle), value: isOn)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Save this card with Onepay").onepay(15, 500, color: t.ink)
                    Paragraph("Pay faster next time, here and at other Onepay merchants", 13, color: t.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 2).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Save this card with Onepay")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: Footer

/// "Secured by onepay · PCI DSS".
struct TrustFooter: View {
    @Environment(\.onepayTheme) private var t
    let bottomInset: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            GlyphView(.shield, color: t.ink3)
            (Text("Secured by ").onepayFont(12).foregroundColor(t.ink3)
                + Text("onepay").onepayFont(12, 700).foregroundColor(t.green))
                .lineHeight(1.4, size: 12)
            Circle().fill(t.line).frame(width: 3, height: 3)
            Text("PCI DSS").onepay(12, color: t.ink3, height: 1.4)
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: max(bottomInset, 24), trailing: 16))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// "15 Nov 2026, 8.04 PM", as on the Flutter receipt.
func formatReceiptDate(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "d MMM yyyy, h.mm a"
    return f.string(from: date)
}
