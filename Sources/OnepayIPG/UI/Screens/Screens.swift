import OnepayCore
import SwiftUI

// MARK: Shell

private struct FlexSpaceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Room left in a ``ScrollableBody`` for its ``FlexSpacer``.
    var flexSpace: CGFloat {
        get { self[FlexSpaceKey.self] }
        set { self[FlexSpaceKey.self] = newValue }
    }
}

/// Flutter's `Spacer` inside a ``ScrollableBody``: takes the height the
/// content leaves free, and none when the content scrolls.
struct FlexSpacer: View {
    @Environment(\.flexSpace) private var space
    var body: some View { Color.clear.frame(height: space).accessibilityHidden(true) }
}

private struct NaturalHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Fills the remaining sheet height; scrolls when the keyboard or a large
/// text size leaves too little room. Content may use one ``FlexSpacer``.
struct ScrollableBody<Content: View>: View {
    var padding = EdgeInsets(top: 18, leading: 16, bottom: 0, trailing: 16)
    /// Called with the height the content needs, spacer excluded, and again
    /// whenever that changes.
    var onNaturalHeight: ((CGFloat) -> Void)?
    @ViewBuilder let content: () -> Content

    @State private var natural: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let space = max(0, geo.size.height - natural)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(padding)
                    .environment(\.flexSpace, space)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: NaturalHeightKey.self, value: g.size.height - space)
                    })
            }
            .noBounce()
        }
        .onPreferenceChange(NaturalHeightKey.self) { h in
            guard abs(h - natural) > 0.5 else { return }
            natural = h
            onNaturalHeight?(h)
        }
    }
}

extension View {
    /// Flutter's clamping scroll physics: no bounce while the content fits.
    @ViewBuilder func noBounce() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }

    /// A full-width text line, aligned like Flutter's stretched `Column`.
    func fullWidth(_ alignment: Alignment = .leading) -> some View {
        frame(maxWidth: .infinity, alignment: alignment)
    }
}

// MARK: Methods

struct MethodsScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController

    var body: some View {
        Group {
            switch c.loadState {
            case .loading:
                skeleton
            case .error:
                loadError
            case .ready:
                if c.methods.isEmpty { noMethods } else { list }
            }
        }
        .screenIn()
    }

    private var list: some View {
        let m = c.methods
        let showCard = m.cardFlow != nil
        let wallets = m.wallets
        let cardIndex = 0
        let walletIndex = showCard ? 1 : 0
        return ScrollableBody {
            if showCard {
                VStack(spacing: 0) {
                    if m.splitCard {
                        MethodRow(title: "Visa or Mastercard", brands: [.visa, .mastercard]) { c.openHostedCard() }
                        Spacer().frame(height: 10)
                        MethodRow(title: "American Express", brands: [.amex, .discover, .diners]) { c.openCard() }
                    } else {
                        MethodRow(title: "Debit or credit card", brands: [.visa, .mastercard, .amex, .discover, .diners],
                                  attachedBelow: c.discountsOffered) { c.openCard() }
                    }
                    if c.discountsOffered {
                        DiscountsLink(attached: true, topPercent: c.topDiscountPercent) { c.openDiscounts() }
                    }
                }
                .staggerRow(cardIndex)
            }
            if !wallets.isEmpty {
                if showCard { Spacer().frame(height: 10) }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Wallets").onepay(13, color: t.ink2)
                        .padding(EdgeInsets(top: 6, leading: 2, bottom: 10, trailing: 2))
                        .accessibilityAddTraits(.isHeader)
                    let rows = stride(from: 0, to: wallets.count, by: 3).map { Array(wallets[$0..<min($0 + 3, wallets.count)]) }
                    ForEach(rows.indices, id: \.self) { r in
                        if r > 0 { Spacer().frame(height: 10) }
                        HStack(spacing: 10) {
                            ForEach(0..<3, id: \.self) { k in
                                if k < rows[r].count {
                                    let w = rows[r][k]
                                    WalletTile(wallet: w) { c.pickWallet(w) }
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                        }
                    }
                }
                .staggerRow(walletIndex)
            }
            FlexSpacer()
        }
    }

    /// Same geometry as the loaded screen (66 pt card row, 84 pt wallet
    /// tiles), so the sheet does not shift when the real rows arrive.
    private var skeleton: some View {
        ScrollableBody {
            ShimmerBox(height: 66, radius: 16)
            if !c.settings.wallets.isEmpty {
                Spacer().frame(height: 10)
                ShimmerBox(height: 14, widthFactor: 0.2)
                    .padding(EdgeInsets(top: 6, leading: 2, bottom: 10, trailing: 2))
                HStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in ShimmerBox(height: 84, radius: 16) }
                }
            }
            FlexSpacer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading payment options")
    }

    private var loadError: some View {
        ScrollableBody {
            MessageCard(
                title: "Couldn't load payment options",
                message: c.loadError?.userMessage ?? "The payment service is unavailable. Please try again shortly."
            )
            FlexSpacer()
            Spacer().frame(height: 14)
            PayButton(label: "Try again") { c.retryLoad() }
            Spacer().frame(height: 2)
        }
    }

    private var noMethods: some View {
        ScrollableBody {
            VStack(alignment: .leading, spacing: 4) {
                Text("No payment methods available").onepay(17, 600, color: t.ink)
                Paragraph("This merchant has no payment method that works in this app. Please contact the merchant.",
                          14, color: t.ink2, height: 1.45)
            }
            .padding(17)
            .fullWidth()
            .box(t.row, radius: 18, border: t.line)
            .accessibilityElement(children: .combine)
            FlexSpacer()
        }
    }
}

// MARK: Discounts

func discountProblemTitle(_ p: DiscountProblem) -> String {
    switch p {
    case .notApplied: return "Discount not applied"
    case .notRemoved: return "Discount not removed"
    }
}

/// The bank offers for this payment. Choosing one applies it and opens the
/// card form; "Pay without a discount" is always there.
struct DiscountsScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController

    var body: some View {
        let full = formatMoney(c.fullAmountMinor, currency: c.request.currency)
        VStack(spacing: 0) {
            // Everything above the buttons scrolls together, so large text
            // and small screens never overflow.
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Card discounts").onepay(20, 600, tracking: -0.01, color: t.ink)
                            .accessibilityAddTraits(.isHeader)
                            .id("top")
                        Spacer().frame(height: 4)
                        Text("Choose an offer, then pay with that bank's card.").onepay(13, color: t.ink2, height: 1.45)
                        Spacer().frame(height: 14)
                        if let problem = c.discountProblem {
                            DiscountNotice(
                                title: discountProblemTitle(problem),
                                message: problem == .notApplied
                                    ? "Your total is still \(full). Try again or choose another offer."
                                    : "Check your connection and try again. No money was taken."
                            )
                            .id(problem)
                            Spacer().frame(height: 14)
                        }
                        content(full)
                    }
                    .fullWidth()
                    .padding(.top, 18)
                }
                .noBounce()
                // The notice sits above the offers: bring it into view.
                .onChange(of: c.discountProblem) { problem in
                    if problem != nil { proxy.scrollTo("top", anchor: .top) }
                }
            }
            Spacer().frame(height: 14)
            if c.discountsState == .error {
                PayButton(label: "Try again") { c.retryDiscounts() }
                Spacer().frame(height: 14)
            }
            OutlineButton(
                label: c.resettingDiscount && c.applyingDiscountId == nil ? "Removing discount…" : "Pay without a discount",
                action: c.discountBusy ? nil : { Task { await c.payWithoutDiscount() } }
            )
        }
        .padding(.horizontal, 16)
        .screenIn()
    }

    @ViewBuilder private func content(_ full: String) -> some View {
        switch c.discountsState {
        case .idle, .loading:
            VStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { _ in ShimmerBox(height: 72, radius: 16) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading discounts")
        case .error:
            MessageCard(tone: .warning, title: "Couldn't load discounts", message: "You can try again, or pay the full \(full) now.")
                .pop()
        case .ready:
            if c.discounts.isEmpty {
                MessageCard(tone: .warning, title: "No discounts for this payment", message: "You can pay the full \(full) now.")
                    .pop()
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(c.discounts.enumerated()), id: \.element.discountId) { i, d in
                        DiscountRow(
                            discount: d, currency: c.request.currency, applied: c.isApplied(d),
                            busy: c.applyingDiscountId == d.discountId,
                            action: c.discountBusy ? nil : { Task { await c.chooseDiscount(d) } }
                        )
                        // Rows further down are below the fold when they enter.
                        .staggerRow(min(i, 5))
                    }
                }
            }
        }
    }
}

// MARK: Card

struct CardScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController
    let allowCardSaving: Bool
    @State private var focus: CardField?

    var body: some View {
        let amount = formatMoney(c.payableMinor, currency: c.request.currency)
        ScrollableBody {
            Text("Card details").onepay(20, 600, tracking: -0.01, color: t.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer().frame(height: 14)
            CardFieldGroup(c: c, focus: $focus)
            discount
            if allowCardSaving {
                Spacer().frame(height: 14)
                SaveCardToggle(isOn: $c.saveCard)
            }
            FlexSpacer()
            Spacer().frame(height: 14)
            PayButton(label: "Pay \(amount)", leading: .lock,
                      action: c.canPayCard ? { focus = nil; Task { await c.submitCard() } } : nil)
            Spacer().frame(height: 14)
            Text("Your bank may ask you to confirm this payment next.").onepay(12, color: t.ink3, height: 1.4)
                .multilineTextAlignment(.center)
                .fullWidth(.center)
            Spacer().frame(height: 4)
        }
        .screenIn()
    }

    /// The way to the discounts, the applied one, or why this card cannot use it.
    @ViewBuilder private var discount: some View {
        let currency = c.request.currency
        let onRemove: (() -> Void)? = c.discountBusy ? nil : { Task { await c.removeDiscount() } }
        if let offer = c.offer {
            Spacer().frame(height: 14)
            if c.cardMatch == .mismatch {
                DiscountNotice(
                    title: "This card isn't in the offer",
                    message: "Use a \(offer.bankName) \(offer.cardLabel), or pay the full price with this one.",
                    action: c.resettingDiscount ? "Removing discount…"
                        : "Remove discount and pay \(formatMoney(c.fullAmountMinor, currency: currency))",
                    onAction: onRemove
                )
                .id("mismatch")
            } else {
                AppliedDiscountStrip(
                    discount: offer, percent: c.discountPercentLabel,
                    savedLabel: formatMoney(c.savedMinor, currency: currency),
                    matches: c.cardMatch == .matches, removing: c.resettingDiscount, onRemove: onRemove
                )
            }
            problem
        } else if c.discountsOffered {
            Spacer().frame(height: 14)
            DiscountsLink(topPercent: nil) { c.openDiscounts() }
            problem
        }
    }

    @ViewBuilder private var problem: some View {
        if let problem = c.discountProblem {
            Spacer().frame(height: 10)
            DiscountNotice(title: discountProblemTitle(problem), message: "Check your connection, then try removing it again.")
                .id("problem")
        }
    }
}

// MARK: Wallet

struct WalletScreen: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.openURL) private var openURL
    @ObservedObject var c: PaymentController

    var body: some View {
        let w = c.wallet
        let waiting = c.step == .walletWait
        ScrollableBody {
            HStack(spacing: 12) {
                WalletMark(wallet: w, size: 40, radius: 12, fontSize: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Pay with \(w.name)").onepay(20, 600, tracking: -0.01, color: t.ink)
                        .accessibilityAddTraits(.isHeader)
                    Paragraph("We'll send a request to approve in the \(w.name) app", 13, color: t.ink2)
                }
                .fullWidth()
            }
            Spacer().frame(height: 14)
            if waiting { self.waiting(w) } else { entry(w) }
        }
        .screenIn()
    }

    @ViewBuilder private func entry(_ w: WalletProvider) -> some View {
        PhoneField(text: $c.phone, enabled: !c.walletSending)
        Spacer().frame(height: 14)
        if let problem = c.walletProblem {
            DiscountNotice(title: problem.title, message: problem.message)
                .id(problem.title + problem.message)
            Spacer().frame(height: 14)
        }
        Paragraph("Use the number registered with \(w.name). You'll have \(Int(c.settings.walletApprovalTimeout / 60)) minutes to approve.",
                  13, color: t.ink2, height: 1.45)
        FlexSpacer()
        PayButton(label: c.walletSending ? "Sending request…" : "Send payment request",
                  action: c.phoneComplete && !c.walletSending ? { Task { await c.sendWalletRequest() } } : nil)
        Spacer().frame(height: 4)
    }

    @ViewBuilder private func waiting(_ w: WalletProvider) -> some View {
        let mm = c.countdownSeconds / 60
        let ss = String(format: "%02d", c.countdownSeconds % 60)
        Spacer().frame(height: 10)
        OnepaySpinner(size: 56, stroke: 4).fullWidth(.center)
        Spacer().frame(height: 16)
        Text("Request sent to +94 \(c.phone)").onepay(17, 600, color: t.ink)
            .multilineTextAlignment(.center).fullWidth(.center)
        Spacer().frame(height: 6)
        Paragraph(c.countdownSeconds > 0
                  ? "Open \(w.name) and approve the payment. This screen updates by itself."
                  : "Checking the result with \(w.name). Keep this open.",
                  14, color: t.ink2, height: 1.45, alignment: .center)
        Spacer().frame(height: 16)
        Text("\(mm):\(ss)").onepay(22, 600, tracking: 0.04, color: t.ink)
            .fullWidth(.center)
            .modifier(Pulse())
            .accessibilityLabel("Time left \(mm) minutes \(ss) seconds")
        FlexSpacer()
        if let link = c.walletAppLink {
            OutlineButton(label: "Open \(w.name)", height: 54, radius: 16, fontSize: 16) { openURL(link) }
            Spacer().frame(height: 14)
        }
        TextAction(label: "Use a different method") { Task { await c.back() } }
            .fullWidth(.center)
    }
}

// MARK: Processing

struct ProcessingScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController

    var body: some View {
        GeometryReader { geo in
            // Scrolls while the keyboard from the form before it is still up.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    OnepaySpinner(size: 72, stroke: 5)
                    Spacer().frame(height: 18)
                    Text(c.processingTitle).onepay(18, 600, color: t.ink).multilineTextAlignment(.center)
                    Spacer().frame(height: 6)
                    Paragraph(message, 14, color: t.ink2, alignment: .center)
                    if c.canCancelProcessing {
                        Spacer().frame(height: 14)
                        TextAction(label: "Cancel") { c.cancelOpening() }
                    }
                }
                .padding(EdgeInsets(top: 28, leading: 24, bottom: 36, trailing: 24))
                .frame(maxWidth: .infinity)
                .frame(minHeight: geo.size.height)
            }
            .noBounce()
        }
        .accessibilityElement(children: .contain)
        .screenIn()
    }

    private var message: String {
        guard c.processingSlow else { return "Usually takes a few seconds. Keep this open." }
        return c.canCancelProcessing
            ? "This is taking longer than usual. You can keep waiting or cancel and try again."
            : "This is taking longer than usual. Please keep this open."
    }
}

// MARK: Success and failure

/// A label over a value, half the row of a receipt.
private struct ReceiptCell: View {
    let label: String
    let value: String
    var tracking: CGFloat = 0
    let labelColor: Color
    let valueColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).onepay(13, color: labelColor)
            Text(value).onepay(13, 500, tracking: tracking, color: valueColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fullWidth()
        .accessibilityElement(children: .combine)
    }
}

/// "LKR 2,020.10" with the currency small, as on the chip.
private func bigAmount(_ currency: String, _ number: String, currencyColor: Color, color: Color) -> some View {
    let size = AmountChip.amountFontSize(number)
    return (Text("\(currency) ").onepayFont(15, 500).foregroundColor(currencyColor)
        + Text(number).onepayFont(size, 600, tracking: -0.02).foregroundColor(color))
        .lineHeight(1.05, size: size)
}

struct SuccessScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController
    let onSaveReceipt: (@MainActor (PaymentReceipt) -> Void)?
    var onNaturalHeight: ((CGFloat) -> Void)?

    var body: some View {
        if let r = c.receipt {
            ScrollableBody(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16), onNaturalHeight: onNaturalHeight) {
                card(r)
                if let onSaveReceipt {
                    Spacer().frame(height: 14)
                    OutlineButton(label: "Save receipt", leading: .download) { onSaveReceipt(r) }
                }
                // The sheet is a little taller than this content, see SheetView.
                FlexSpacer()
                Spacer().frame(height: 28)
                PayButton(label: "Back to \(c.request.merchantName)") { c.close() }
                if c.settings.successAutoCloseDelay != nil {
                    Spacer().frame(height: 14)
                    Text("Returning automatically in a moment").onepay(12, color: t.ink3, height: 1.4)
                        .multilineTextAlignment(.center).fullWidth(.center)
                }
                Spacer().frame(height: 4)
            }
            .screenIn()
        }
    }

    private func card(_ r: PaymentReceipt) -> some View {
        let number = formatAmount(r.amountMinor)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                AnimatedTick()
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(t.leaf))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Paid").onepay(22, 600, tracking: -0.01, color: t.chipText, height: 1.15)
                    Text("\(c.request.merchantName) has your order").onepay(13, color: t.chipSub)
                        .lineLimit(2)
                }
                .fullWidth()
            }
            Spacer().frame(height: 18)
            bigAmount(r.currency, number, currencyColor: t.chipSub, color: t.chipText)
            if r.discountMinor > 0 {
                Spacer().frame(height: 10)
                HStack(spacing: 10) {
                    StrikeText(text: formatMoney(r.amountBeforeDiscountMinor, currency: r.currency), size: 14, color: t.chipSub)
                    DiscountBadge(text: "You saved \(formatMoney(r.discountMinor, currency: r.currency))")
                }
            }
            Spacer().frame(height: 18)
            Rectangle().fill(Color.white.opacity(0x24 / 255)).frame(height: 1)
            Spacer().frame(height: 18)
            HStack(alignment: .top, spacing: 12) {
                ReceiptCell(label: "Paid with", value: r.paidWith, labelColor: t.chipSub, valueColor: t.chipText)
                ReceiptCell(label: "Reference", value: r.reference, tracking: 0.03, labelColor: t.chipSub, valueColor: t.chipText)
            }
            Spacer().frame(height: 14)
            HStack(alignment: .top, spacing: 12) {
                ReceiptCell(label: "Date", value: formatReceiptDate(r.paidAt), labelColor: t.chipSub, valueColor: t.chipText)
                ReceiptCell(label: "Order", value: r.orderId, labelColor: t.chipSub, valueColor: t.chipText)
            }
        }
        .padding(EdgeInsets(top: 22, leading: 20, bottom: 18, trailing: 20))
        .fullWidth()
        .background(RoundedRectangle(cornerRadius: 22).fill(t.pine))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Paid \(formatMoney(r.amountMinor, currency: r.currency)) to \(c.request.merchantName)")
        .pop()
    }
}

/// The failure card for a payment that never reached the card service (no
/// connection, timeout, a service or setup error) or whose merchant has no
/// card gateway. It keeps the sheet open; the button depends on the error.
struct FailedRetryScreen: View {
    @ObservedObject var c: PaymentController

    var body: some View {
        ScrollableBody {
            MessageCard(title: c.failureTitle, message: c.failureMessage).pop()
            FlexSpacer()
            Spacer().frame(height: 14)
            PayButton(label: c.retryLabel, action: c.discountBusy ? nil : { Task { await c.retry() } })
            if c.offersOtherMethods {
                Spacer().frame(height: 14)
                OutlineButton(label: "Choose a different method",
                              action: c.discountBusy ? nil : { Task { await c.goToMethods() } })
            }
            Spacer().frame(height: 2)
        }
        .screenIn()
    }
}

/// The final failure card, laid out like the receipt: what failed, the
/// amount and whether money moved, why, and the payment's details.
struct FailedScreen: View {
    @Environment(\.onepayTheme) private var t
    @ObservedObject var c: PaymentController
    var onNaturalHeight: ((CGFloat) -> Void)?

    var body: some View {
        ScrollableBody(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16), onNaturalHeight: onNaturalHeight) {
            card
            // The sheet is a little taller than this content, see SheetView.
            FlexSpacer()
            Spacer().frame(height: 28)
            PayButton(label: "Back to \(c.request.merchantName)") { c.close() }
            if c.failureAutoCloses {
                Spacer().frame(height: 14)
                Text("Returning automatically in a moment").onepay(12, color: t.ink3, height: 1.4)
                    .multilineTextAlignment(.center).fullWidth(.center)
            }
            Spacer().frame(height: 4)
        }
        .screenIn()
    }

    private var card: some View {
        let amount = formatAmount(c.payableMinor)
        // After an unconfirmed payment money may have moved, so never claim it
        // was not charged.
        let notCharged = c.canRetry
        let tried = c.paidWith
        let size = AmountChip.amountFontSize(amount)
        var amountText = Text("\(c.request.currency) ").onepayFont(15, 500).foregroundColor(t.ink2)
            + Text(amount).onepayFont(size, 600, tracking: -0.02).foregroundColor(t.ink)
        if notCharged {
            amountText = amountText + Text("   Not charged").onepayFont(13, 600).foregroundColor(t.brick)
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                AnimatedTick(cross: true)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(t.brick))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Payment failed").onepay(22, 600, tracking: -0.01, color: t.ink, height: 1.15)
                    Text(notCharged
                         ? "\(c.request.merchantName) didn't receive this payment"
                         : "\(c.request.merchantName) hasn't confirmed this payment")
                        .onepay(13, color: t.ink2)
                        .lineLimit(2)
                }
                .fullWidth()
            }
            Spacer().frame(height: 18)
            amountText.lineHeight(1.05, size: size)
            Spacer().frame(height: 18)
            Text(c.failureTitle).onepay(15, 600, color: t.ink)
            Spacer().frame(height: 4)
            Paragraph(c.failureMessage, 14, color: t.ink2, height: 1.45)
            Spacer().frame(height: 18)
            Rectangle().fill(t.brickBorder).frame(height: 1)
            Spacer().frame(height: 18)
            HStack(alignment: .top, spacing: 12) {
                ReceiptCell(label: "Tried with", value: tried.isEmpty ? "—" : tried, labelColor: t.ink2, valueColor: t.ink)
                ReceiptCell(label: "Reference", value: c.transaction?.ipgTransactionId ?? "—", tracking: 0.03,
                            labelColor: t.ink2, valueColor: t.ink)
            }
            Spacer().frame(height: 14)
            HStack(alignment: .top, spacing: 12) {
                ReceiptCell(label: "Date", value: formatReceiptDate(c.failedAt), labelColor: t.ink2, valueColor: t.ink)
                ReceiptCell(label: "Order", value: c.request.orderId, labelColor: t.ink2, valueColor: t.ink)
            }
        }
        .padding(EdgeInsets(top: 23, leading: 21, bottom: 19, trailing: 21))
        .fullWidth()
        .box(t.brickBg, radius: 22, border: t.brickBorder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(c.failureTitle). \(c.failureMessage)")
        .pop()
    }
}
