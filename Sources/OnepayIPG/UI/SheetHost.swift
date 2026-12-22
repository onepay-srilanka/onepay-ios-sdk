import Combine
import CoreImage
import OnepayCore
import SwiftUI
import UIKit

/// Presents the sheet full screen over the app with a transparent background,
/// so the SwiftUI view draws the dimmed backdrop and the bottom sheet itself.
/// This gives the same look on iOS 15, where native sheet detents cannot take
/// custom heights.
final class SheetHostingController: UIHostingController<AnyView> {
    private let controller: PaymentController
    private let backdrop = Backdrop()
    private var completion: (@MainActor (PaymentResult) -> Void)?
    private var finished = false

    init(controller: PaymentController, config: OnepayConfig, completion: @escaping @MainActor (PaymentResult) -> Void) {
        self.controller = controller
        self.completion = completion
        let box = DismissBox()
        let backdrop = self.backdrop
        super.init(rootView: AnyView(SheetRoot(controller: controller, config: config, backdrop: backdrop,
                                               onDismissed: { box.action?() })))
        box.action = { [weak self] in self?.finish() }
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        view.backgroundColor = .clear
        // A swipe down must not end a payment that is under way.
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        controller.start()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        backdrop.capture(presentingViewController?.view.window)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // The app behind lays itself out again: blur the new layout.
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.backdrop.capture(self?.presentingViewController?.view.window)
        }
    }

    /// The closing animation has run; leave and report the result once.
    private func finish() {
        guard !finished else { return }
        finished = true
        let result = controller.result ?? .cancelled
        let completion = self.completion
        self.completion = nil
        presentingViewController?.dismiss(animated: false) { completion?(result) } ?? completion?(result)
    }

    /// Escape on a keyboard closes the sheet where the close button would.
    override func accessibilityPerformEscape() -> Bool {
        guard controller.canClose else { return false }
        controller.close()
        return true
    }
}

@MainActor
private final class DismissBox {
    var action: (() -> Void)?
}

/// The app behind the sheet, blurred like Flutter's 2 px `BackdropFilter`
/// (a Gaussian blur, sigma 2 pt). The app does not change while the sheet
/// is up, so one snapshot serves the whole payment.
@MainActor
final class Backdrop: ObservableObject {
    @Published private(set) var image: UIImage?
    private static let context = CIContext(options: [.cacheIntermediates: false])

    func capture(_ window: UIWindow?) {
        guard let window, window.bounds.width > 0, window.bounds.height > 0 else { return }
        let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
        let snapshot = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let input = CIImage(image: snapshot) else { return }
        let scale = snapshot.scale
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: 2 * Double(scale))
            .cropped(to: input.extent)
        guard let cg = Self.context.createCGImage(blurred, from: input.extent) else { return }
        image = UIImage(cgImage: cg, scale: scale, orientation: .up)
    }
}

/// Scrim, sheet and their open and close animations.
struct SheetRoot: View {
    @ObservedObject var controller: PaymentController
    let config: OnepayConfig
    @ObservedObject var backdrop: Backdrop
    let onDismissed: () -> Void

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The keyboard's height over the bottom of the screen, as Flutter's
    /// `viewInsets.bottom`.
    @State private var keyboard: CGFloat = 0
    @State private var sheetShown = false
    @State private var scrimShown = false
    @State private var obscured = false

    private var theme: OnepayTheme {
        if let theme = config.theme { return theme }
        switch config.themeMode {
        case .light: return .light
        case .dark: return .dark
        case .system: return systemScheme == .dark ? .dark : .light
        }
    }

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let screenHeight = geo.size.height + insets.top + insets.bottom
            ZStack(alignment: .bottom) {
                // Scrim: pine at 46% over the app, blurred by 2 pt.
                ZStack {
                    if let image = backdrop.image {
                        Image(uiImage: image).resizable().frame(width: geo.size.width + insets.leading + insets.trailing,
                                                                height: screenHeight)
                    }
                    theme.scrim
                }
                .compositingGroup()
                .opacity(scrimShown ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture { if controller.step == .methods { controller.close() } }
                .accessibilityHidden(true)

                SheetView(
                    c: controller, config: config, safeTop: insets.top, safeBottom: insets.bottom,
                    keyboard: keyboard, screenHeight: screenHeight
                )
                .overlay(privacyCover)
                .modifier(FrameOffset(y: sheetShown ? 0 : screenHeight))
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .environment(\.onepayTheme, theme)
        .environment(\.colorScheme, theme.colorScheme)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onAppear(perform: open)
        .onChange(of: controller.result) { result in
            if result != nil { closeSheet() }
        }
        // Hide card fields from the app switcher snapshot.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            obscured = controller.step == .card
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            obscured = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) {
            keyboardChanged($0)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) {
            keyboardChanged($0, hiding: true)
        }
    }

    private func keyboardChanged(_ note: Notification, hiding: Bool = false) {
        let info = note.userInfo ?? [:]
        let frame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
        let height = hiding ? 0 : max(0, UIScreen.main.bounds.maxY - frame.minY)
        guard height != keyboard else { return }
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        // The keyboard's own curve, close to UIKit's.
        withAnimation(reduceMotion ? nil : .timingCurve(0.38, 0.7, 0.125, 1, duration: max(duration, 0.01))) {
            keyboard = height
        }
    }

    /// The sheet slides up from below the screen (620 ms, the journey curve)
    /// while the scrim fades in (500 ms, ease).
    private func open() {
        let m = OnepayMotion(reduced: reduceMotion)
        withAnimation(m.curve(OnepayMotion.sheetOpen)) { sheetShown = true }
        withAnimation(m.timing(.ease, OnepayMotion.scrim)) { scrimShown = true }
    }

    /// The route animation reversed: the sheet drops on the flipped
    /// ease-in-cubic curve; the scrim fades over its last 500 ms.
    private func closeSheet() {
        let m = OnepayMotion(reduced: reduceMotion)
        let total = OnepayMotion.sheetOpen
        withAnimation(m.timing(CubicBezier.easeInCubic.flipped, total)) { sheetShown = false }
        withAnimation(m.timing(CubicBezier.ease.flipped, OnepayMotion.scrim, delay: total - OnepayMotion.scrim)) {
            scrimShown = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : total)) { onDismissed() }
    }

    @ViewBuilder private var privacyCover: some View {
        if obscured {
            RoundedCorners(top: 28).fill(theme.sheet)
                .overlay(GlyphView(.lock, color: theme.ink3, width: 28))
        }
    }
}

/// Sheet heights per step, from the canvas (points at 390 x 844), as in the
/// Flutter SDK.
private func baseHeight(
    _ step: PaymentStep, cardSavingShown: Bool, recoverable: Bool, discountProblem: Bool,
    walletProblem: Bool, discountMismatch: Bool, discountsFailed: Bool
) -> CGFloat {
    /// Room for a discount notice (two or three lines) and the gap under it.
    let notice: CGFloat = 90
    switch step {
    case .methods:
        return 570
    case .discounts:
        return (discountsFailed ? 536 : 650) + (discountProblem ? notice : 0)
    case .card:
        // The "Save this card" toggle (68) and the gap above it (14).
        return (cardSavingShown ? 666 : 666 - 82) + (discountMismatch ? 38 : 0) + (discountProblem ? notice : 0)
    case .hosted:
        return 776
    case .wallet, .walletWait:
        return 576 + (walletProblem ? notice : 0)
    case .processing:
        return 446
    case .success:
        // Only for the first frame: the sheet then fits its content.
        return 500
    case .failed:
        return recoverable ? 536 : 580
    }
}

/// Journey progress per step.
private func journey(_ step: PaymentStep) -> CGFloat {
    switch step {
    case .methods: return 0.18
    case .discounts: return 0.30
    case .card, .wallet, .walletWait: return 0.45
    case .hosted: return 0.70
    case .processing: return 0.85
    case .success, .failed: return 1
    }
}

/// Free space above the button of the Paid and final failed screens, on top
/// of their 28 pt gap.
private let receiptBreathing: CGFloat = 92

/// Below this height the amount chip and the trust footer make way for the
/// step itself: a keyboard in landscape or on a very small phone.
private let minHeightForChrome: CGFloat = 300

private struct FooterHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The sheet: grabber or session warning, close and back buttons, amount
/// chip, the current screen and the trust footer, with the journey line on
/// its top edge.
struct SheetView: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var c: PaymentController
    let config: OnepayConfig
    let safeTop: CGFloat
    let safeBottom: CGFloat
    let keyboard: CGFloat
    let screenHeight: CGFloat

    /// Height, without the extra safe area, that fits the Paid or the final
    /// failed screen.
    @State private var receiptHeight: CGFloat?
    @State private var footerHeight: CGFloat = 0
    /// The height on screen; follows the wanted height over 450 ms.
    @State private var shownHeight: CGFloat?

    /// Flutter's `padding.bottom`: the home indicator area, none while the
    /// keyboard covers it.
    private var bottomPadding: CGFloat { keyboard > 0 ? max(0, safeBottom - keyboard) : safeBottom }

    /// Safe area below the sheet beyond the 24 pt every step already includes.
    private var safeExtra: CGFloat { min(max(bottomPadding - 24, 0), 40) }

    private var finalFailure: Bool { c.step == .failed && !c.recoverableFailure }

    private var targetHeight: CGFloat {
        let fitted = c.step == .success || finalFailure ? receiptHeight : nil
        let wanted = (fitted ?? baseHeight(
            c.step, cardSavingShown: config.allowCardSaving, recoverable: c.recoverableFailure,
            discountProblem: c.discountProblem != nil, walletProblem: c.walletProblem != nil,
            discountMismatch: c.cardMatch == .mismatch, discountsFailed: c.discountsState == .error
        )) + safeExtra
        let available = screenHeight - safeTop - 8 - keyboard
        return wanted > available ? max(0, available) : wanted
    }

    var body: some View {
        let target = targetHeight
        sheet(height: shownHeight ?? target)
            .modifier(AnimatedHeight(height: shownHeight ?? target))
            .padding(.bottom, keyboard)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .onChange(of: target) { new in
                if reduceMotion || shownHeight == nil { shownHeight = new; return }
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: OnepayMotion.sheetHeight)) { shownHeight = new }
            }
            .onAppear { shownHeight = target }
            .onChange(of: c.step) { _ in receiptHeight = nil }
    }

    /// The Paid / final failed content reported its height.
    private func fitReceipt(_ content: CGFloat) {
        // Grabber row and footer; the safe area is added again in targetHeight.
        let chrome = 42 + footerHeight - safeExtra
        receiptHeight = (chrome + content + receiptBreathing).rounded(.up)
    }

    private func sheet(height: CGFloat) -> some View {
        let step = c.step
        let tight = height < minHeightForChrome
        let showChip: Bool = {
            switch step {
            case .success: return false
            case .failed: return c.recoverableFailure
            default: return true
            }
        }()
        return VStack(spacing: 0) {
            header
            if showChip && !tight {
                AmountChip(
                    request: c.request, compact: step != .methods, amountMinor: c.payableMinor,
                    fullAmountMinor: c.fullAmountMinor, discountPercent: c.hasDiscount ? c.discountPercentLabel : nil
                )
            }
            screen
                .id(screenKey)
                .frame(maxHeight: .infinity)
            if !tight {
                TrustFooter(bottomInset: bottomPadding)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: FooterHeightKey.self, value: g.size.height)
                    })
            }
        }
        .onPreferenceChange(FooterHeightKey.self) { footerHeight = $0 }
        .frame(maxWidth: .infinity)
        .background(
            RoundedCorners(top: 28).fill(t.sheet)
                .shadow(color: t.shadow, radius: 20, x: 0, y: -12)
        )
        .overlay(JourneyLine(progress: journey(step), failed: finalFailure), alignment: .top)
        .clipShape(RoundedCorners(top: 28))
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { if c.canClose { c.close() } }
    }

    /// Grabber row (close / back sit on it).
    private var header: some View {
        ZStack(alignment: .top) {
            Group {
                if c.sessionEndingSoon {
                    SessionWarning(secondsLeft: c.sessionSecondsLeft).transition(.opacity)
                } else {
                    Capsule().fill(t.line).frame(width: 40, height: 4).padding(.top, 10)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .linear(duration: OnepayMotion.sheetHeight), value: c.sessionEndingSoon)
            HStack(spacing: 0) {
                if c.canGoBack && c.step != .walletWait {
                    CircleIconButton(glyph: .back, label: "Back") { Task { await c.back() } }
                }
                Spacer(minLength: 0)
                if c.canClose {
                    CircleIconButton(glyph: .close, label: "Close payment sheet") { c.close() }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
        }
        .frame(height: 42, alignment: .top)
    }

    /// The wallet steps share one screen, so it is not rebuilt between them.
    private var screenKey: String {
        switch c.step {
        case .walletWait: return "wallet"
        default: return "\(c.step)"
        }
    }

    @ViewBuilder private var screen: some View {
        switch c.step {
        case .methods: MethodsScreen(c: c)
        case .discounts: DiscountsScreen(c: c)
        case .card: CardScreen(c: c, allowCardSaving: config.allowCardSaving)
        case .hosted: HostedScreen(c: c)
        case .wallet, .walletWait: WalletScreen(c: c)
        case .processing: ProcessingScreen(c: c)
        case .success: SuccessScreen(c: c, onSaveReceipt: config.onSaveReceipt, onNaturalHeight: fitReceipt)
        case .failed:
            if c.recoverableFailure {
                FailedRetryScreen(c: c)
            } else {
                FailedScreen(c: c, onNaturalHeight: fitReceipt)
            }
        }
    }
}

/// A height that is laid out again on every frame of its animation, like
/// Flutter's `AnimatedContainer`, so the content follows the sheet's edge.
private struct AnimatedHeight: ViewModifier, Animatable {
    var height: CGFloat

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(height: height)
    }
}

/// "Your payment session ends in 0:45", in place of the grabber while the
/// session's last minute runs. The sheet closes by itself when it reaches 0.
private struct SessionWarning: View {
    @Environment(\.onepayTheme) private var t
    let secondsLeft: Int

    var body: some View {
        let text = "Your payment session ends in \(secondsLeft / 60):\(String(format: "%02d", secondsLeft % 60))"
        HStack(spacing: 6) {
            Circle().fill(t.amber).frame(width: 6, height: 6)
            Text(text).onepay(12, 600, color: t.amber).lineLimit(1)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Capsule().fill(t.amberBg))
        .overlay(Capsule().strokeBorder(t.amberBorder, lineWidth: 1))
        // Clear of the back and close buttons on either side.
        .padding(EdgeInsets(top: 8, leading: 56, bottom: 0, trailing: 56))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The 3 pt progress line along the top of the sheet.
private struct JourneyLine: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let progress: CGFloat
    /// Turns the line red when the payment failed.
    let failed: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(t.line2)
                RoundedCorners(top: 0, bottom: 0).fill(failed ? t.brick : t.leaf)
                    .modifier(TrailingRadius(radius: 2))
                    .frame(width: geo.size.width * progress)
                    .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: OnepayMotion.journey),
                               value: progress)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Rounds the right end of the journey fill.
private struct TrailingRadius: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        var shape = RoundedCorners(0)
        shape.topTrailing = radius
        shape.bottomTrailing = radius
        return content.clipShape(shape)
    }
}
