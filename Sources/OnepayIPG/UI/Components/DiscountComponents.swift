import OnepayCore
import SwiftUI

/// "Card discounts available" on mint: attached under the card row on the
/// payment options (`attached`), or on its own on the card form.
struct DiscountsLink: View {
    @Environment(\.onepayTheme) private var t
    var attached = false
    /// Shown as "Up to 15% off" once the discounts are loaded.
    let topPercent: String?
    let action: () -> Void

    var body: some View {
        let outer = attached ? RoundedCorners(bottom: 16) : RoundedCorners(16)
        let inner = attached ? RoundedCorners(bottom: 15) : RoundedCorners(15)
        Button(action: action) {
            HStack(spacing: 0) {
                GlyphView(.tag, color: t.save)
                Spacer().frame(width: 10)
                Text("Card discounts available").onepay(14, 600, color: t.save).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let topPercent {
                    Spacer().frame(width: 10)
                    Text("Up to \(topPercent)% off").onepay(13, color: t.save)
                        .brandIn(delay: OnepayMotion.badgeDelay)
                }
                Spacer().frame(width: 10)
                GlyphView(.chevron, color: t.save)
            }
            .padding(.horizontal, attached ? 15 : 13)
            .frame(maxHeight: .infinity)
            .background(inner.fill(t.mint))
            // A 1 pt line without a top edge when attached: the row above has one.
            .padding(EdgeInsets(top: attached ? 0 : 1, leading: 1, bottom: 1, trailing: 1))
            .frame(height: 48)
            .background(outer.fill(attached ? t.line : t.mintBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(topPercent.map { "Card discounts available, up to \($0)% off" } ?? "Card discounts available")
    }
}

/// The bank's logo, or its initials when it has none (or it does not load).
struct BankMark: View {
    let discount: CardDiscount
    var size: CGFloat = 40
    var radius: CGFloat = 12
    var fontSize: CGFloat = 14

    private static let colors: [UInt32] = [0x1D3B8B, 0x0F6E7C, 0x7A3B52, 0x5B4B9A]

    var body: some View {
        Group {
            if let url = discount.bankLogo {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        // Logos are drawn for a white ground.
                        image.resizable().interpolation(.medium).scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white)
                    } else {
                        initials
                    }
                }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .accessibilityHidden(true)
    }

    private var initials: some View {
        Text(discount.initials).onepay(fontSize, 700, color: .white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: Self.colors[abs(discount.bankId) % Self.colors.count]))
    }
}

/// One bank offer: who, which card, how much off and what to pay.
struct DiscountRow: View {
    @Environment(\.onepayTheme) private var t
    let discount: CardDiscount
    let currency: String
    let applied: Bool
    /// Shows a ring while this offer is being applied.
    let busy: Bool
    let action: (() -> Void)?

    var body: some View {
        let d = discount
        let price = formatAmount(d.amountAfterMinor)
        Button(action: { action?() }) {
            HStack(spacing: 0) {
                BankMark(discount: d, size: 40, radius: 12, fontSize: 14)
                Spacer().frame(width: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.bankName).onepay(16, 600, color: t.ink).lineLimit(1)
                    Text(d.cardLabel).onepay(13, color: t.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: 12)
                if busy {
                    OnepaySpinner(size: 24, stroke: 2.5)
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(d.percentLabel)% off").onepay(16, 600, color: t.save)
                        Text(applied ? "Applied" : "Pay \(price)").onepay(13, color: t.ink2)
                    }
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 11)
            .frame(minHeight: 72)
            .box(applied ? t.mint : t.row, radius: 16, border: applied ? t.green : t.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(action == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(d.bankName), \(d.cardLabel), \(d.percentLabel)% off, "
            + (applied ? "applied" : "pay \(currency) \(price)"))
        .accessibilityAddTraits(applied ? [.isButton, .isSelected] : .isButton)
    }
}

/// Amber note: something about the discount (or a wallet request that was not
/// sent) needs attention, but no payment failed. `action` adds a text button
/// under the message.
struct DiscountNotice: View {
    @Environment(\.onepayTheme) private var t
    let title: String
    let message: String
    var action: String?
    var onAction: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("!").onepay(13, 700, color: .white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(t.amber))
                .brandIn()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).onepay(15, 600, color: t.ink)
                    Paragraph(message, 13, color: t.ink2, height: 1.45)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title). \(message)")
                if let action { DiscountAction(label: action, action: onAction) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 13, leading: 13, bottom: action == nil ? 13 : 5, trailing: 13))
        .box(t.amberBg, radius: 16, border: t.amberBorder)
        .screenIn()
    }
}

/// Text button in the saving colour, 44 pt high, aligned to its text.
struct DiscountAction: View {
    @Environment(\.onepayTheme) private var t
    let label: String
    let action: (() -> Void)?

    var body: some View {
        Button(action: { action?() }) {
            Text(label).onepay(14, 600, color: t.save)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .disabled(action == nil)
        .accessibilityLabel(label)
    }
}

/// The applied discount on the card form. Its mark turns into a drawn tick
/// once the typed card fits the offer.
struct AppliedDiscountStrip: View {
    @Environment(\.onepayTheme) private var t
    let discount: CardDiscount
    let percent: String
    /// "LKR 303.00".
    let savedLabel: String
    let matches: Bool
    let removing: Bool
    let onRemove: (() -> Void)?

    var body: some View {
        let title = matches ? "Your card qualifies" : "\(percent)% off with \(discount.bankName)"
        let text = matches ? "You save \(savedLabel)" : "Enter your \(discount.cardLabel)"
        HStack(spacing: 0) {
            if matches {
                AnimatedTick(size: 20)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(t.green))
                    .brandIn()
            } else {
                BankMark(discount: discount, size: 34, radius: 10, fontSize: 13)
            }
            Spacer().frame(width: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).onepay(15, 600, color: t.ink).lineLimit(1)
                Text(text).onepay(13, color: t.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title). \(text)")
            DiscountAction(label: removing ? "Removing…" : "Remove", action: onRemove)
                .padding(.horizontal, 8)
        }
        .padding(EdgeInsets(top: 8, leading: 13, bottom: 8, trailing: 5))
        .frame(minHeight: 60)
        .box(t.mint, radius: 16, border: t.mintBorder)
        .screenIn()
    }
}

/// An amber (warning) or brick (error) card with a 32 pt "!" and a 17 pt
/// title: "Couldn't load ...", the short failure card.
struct MessageCard: View {
    @Environment(\.onepayTheme) private var t
    enum Tone { case warning, error }
    var tone: Tone = .error
    let title: String
    let message: String

    var body: some View {
        let mark = tone == .warning ? t.amber : t.brick
        HStack(alignment: .top, spacing: 12) {
            Text("!").onepay(16, 700, color: .white)
                .frame(width: 32, height: 32).background(Circle().fill(mark))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).onepay(17, 600, color: t.ink)
                Paragraph(message, 14, color: t.ink2, height: 1.45)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(17)
        .box(tone == .warning ? t.amberBg : t.brickBg, radius: 18, border: tone == .warning ? t.amberBorder : t.brickBorder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(message)")
    }
}
