import CoreText
import SwiftUI
import UIKit

/// Colours of the payment sheet. Start from ``light`` or ``dark`` and change
/// what you need:
///
/// ```swift
/// var theme = OnepayTheme.light
/// theme.green = Color(red: 0.1, green: 0.3, blue: 0.8)
/// OnepayConfig(..., theme: theme)
/// ```
public struct OnepayTheme: Equatable, Sendable {
    /// Buttons and links.
    public var green: Color
    /// Progress, success marks.
    public var leaf: Color
    /// The amount chip.
    public var pine: Color
    /// Primary, secondary and tertiary text.
    public var ink: Color
    public var ink2: Color
    public var ink3: Color
    /// Behind web pages and skeletons.
    public var mist: Color
    /// Sheet background.
    public var sheet: Color
    public var line: Color
    public var line2: Color
    /// Method rows and fields.
    public var row: Color
    public var amber: Color
    public var amberBg: Color
    public var amberBorder: Color
    public var brick: Color
    public var brickBg: Color
    public var brickBorder: Color
    public var mint: Color
    public var mintBorder: Color
    public var save: Color
    public var chipText: Color
    public var chipSub: Color
    public var chipIconBg: Color
    public var chipIconFg: Color
    public var scrim: Color
    public var shadow: Color
    public var toggleOff: Color
    public var colorScheme: ColorScheme

    public static let light = OnepayTheme(
        green: Color(hex: 0x11894B), leaf: Color(hex: 0x0DAE56), pine: Color(hex: 0x0B2E1D),
        ink: Color(hex: 0x14211A), ink2: Color(hex: 0x56675D), ink3: Color(hex: 0x8A978F),
        mist: Color(hex: 0xF1F5F2), sheet: Color(hex: 0xFFFFFF), line: Color(hex: 0xD9E3DC),
        line2: Color(hex: 0xEAF0EC), row: Color(hex: 0xFFFFFF),
        amber: Color(hex: 0xA8640C), amberBg: Color(hex: 0xFBF1E3), amberBorder: Color(hex: 0xEBD3AE),
        brick: Color(hex: 0xC4382C), brickBg: Color(hex: 0xFBEAE8), brickBorder: Color(hex: 0xEBC3BE),
        mint: Color(hex: 0xE4F4EA), mintBorder: Color(hex: 0xBFE3CC), save: Color(hex: 0x0B6B39),
        chipText: Color(hex: 0xFFFFFF), chipSub: Color(hex: 0x9FD3B6),
        chipIconBg: Color(hex: 0x1F4A35), chipIconFg: Color(hex: 0xBDEBD0),
        scrim: Color(hex: 0x0B2E1D, alpha: 0x75 / 255), shadow: Color(hex: 0x0B2E1D, alpha: 0x2E / 255),
        toggleOff: Color(hex: 0xC9D4CD), colorScheme: .light
    )

    public static let dark = OnepayTheme(
        green: Color(hex: 0x11894B), leaf: Color(hex: 0x0DAE56), pine: Color(hex: 0x0A1F15),
        ink: Color(hex: 0xEEF4F0), ink2: Color(hex: 0xAEBDB4), ink3: Color(hex: 0x7A8A80),
        mist: Color(hex: 0x0E1A13), sheet: Color(hex: 0x15241B), line: Color(hex: 0x2A3B31),
        line2: Color(hex: 0x1E2F25), row: Color(hex: 0x1B2C22),
        amber: Color(hex: 0xA8640C), amberBg: Color(hex: 0x2E2210), amberBorder: Color(hex: 0x5A4420),
        brick: Color(hex: 0xC4382C), brickBg: Color(hex: 0x331A17), brickBorder: Color(hex: 0xEBC3BE),
        mint: Color(hex: 0x163325), mintBorder: Color(hex: 0x28533D), save: Color(hex: 0x7FDCA6),
        chipText: Color(hex: 0xFFFFFF), chipSub: Color(hex: 0x8FCFA9),
        chipIconBg: Color(hex: 0x1F4A35), chipIconFg: Color(hex: 0xBDEBD0),
        scrim: Color(hex: 0x0B2E1D, alpha: 0x75 / 255), shadow: Color(hex: 0x000000, alpha: 0x80 / 255),
        toggleOff: Color(hex: 0x2A3B31), colorScheme: .dark
    )
}

/// Light, dark, or follow the app.
public enum OnepayThemeMode: Sendable {
    case system, light, dark
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = OnepayTheme.light
}

extension EnvironmentValues {
    var onepayTheme: OnepayTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

// MARK: Typography

/// Hanken Grotesk (SIL OFL), bundled as one variable font and registered for
/// this process only, so the app needs no Info.plist entry. Every weight is
/// set through the `wght` axis, as the Flutter SDK does.
enum OnepayFont {
    /// PostScript name of the font's default (400) instance.
    private static let baseName: String? = {
        // SwiftPM keeps the Fonts folder; CocoaPods copies resources flat.
        guard let url = Bundle.onepay.url(forResource: "HankenGrotesk-Variable", withExtension: "ttf", subdirectory: "Fonts")
            ?? Bundle.onepay.url(forResource: "HankenGrotesk-Variable", withExtension: "ttf") else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return nil }
        let names = descriptors.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
        return names.first(where: { $0 == "HankenGrotesk-Regular" }) ?? names.first
    }()

    /// The `wght` axis tag.
    private static let weightAxis = 0x7767_6874

    /// Line height of the font as a multiple of its size (ascent + descent).
    static let naturalLineHeight: CGFloat = {
        let f = uiFont(100, weight: 400, scaled: false)
        return f.lineHeight / 100
    }()

    /// `size` scaled for Dynamic Type, at the exact `weight` (100-900).
    static func font(_ size: CGFloat, weight: CGFloat) -> Font {
        Font(uiFont(size, weight: weight) as CTFont)
    }

    /// `size` scaled for Dynamic Type, like Flutter's text scaler.
    static func scaled(_ size: CGFloat) -> CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
    }

    static func uiFont(_ size: CGFloat, weight: CGFloat, scaled: Bool = true) -> UIFont {
        let pointSize = scaled ? Self.scaled(size) : size
        guard let name = baseName else {
            return .monospacedDigitSystemFont(ofSize: pointSize, weight: systemWeight(weight))
        }
        var descriptor = CTFontDescriptorCreateWithNameAndSize(name as CFString, pointSize)
        descriptor = CTFontDescriptorCreateCopyWithVariation(descriptor, weightAxis as CFNumber, weight)
        // Tabular figures, so amounts do not shift while they count.
        descriptor = CTFontDescriptorCreateCopyWithFeature(
            descriptor, kNumberSpacingType as CFNumber, kMonospacedNumbersSelector as CFNumber
        )
        return CTFontCreateWithFontDescriptor(descriptor, pointSize, nil) as UIFont
    }

    private static func systemWeight(_ w: CGFloat) -> UIFont.Weight {
        switch w {
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        default: return .bold
        }
    }
}

extension Text {
    /// Text in the sheet's font: `size` points (scaled), `weight` 100-900 and
    /// `tracking` as a fraction of the size (Flutter's `letterSpacing / size`).
    func onepayFont(_ size: CGFloat, _ weight: CGFloat = 400, tracking: CGFloat = 0) -> Text {
        font(OnepayFont.font(size, weight: weight)).tracking(OnepayFont.scaled(size) * tracking)
    }
}

extension Text {
    /// Text in the sheet's font and colour, `height` x `size` tall per line.
    /// The default 1.43 is what the Flutter SDK's text inherits from the
    /// Material 3 body style around the sheet.
    func onepay(_ size: CGFloat, _ weight: CGFloat = 400, tracking: CGFloat = 0, color: Color,
                height: CGFloat = 1.43) -> some View {
        onepayFont(size, weight, tracking: tracking).foregroundColor(color).lineHeight(height, size: size)
    }
}

/// Wrapping text, broken into lines the way Flutter breaks them: greedily,
/// each line taking as many words as fit. SwiftUI's `Text` moves a word down
/// rather than leave one alone on the last line, which Flutter never does, so
/// the lines are found with CoreText (which does not) and set as hard breaks.
/// Fills the width it is offered.
struct Paragraph: View {
    let text: String
    var size: CGFloat
    var weight: CGFloat = 400
    var tracking: CGFloat = 0
    var color: Color
    var height: CGFloat = 1.43
    var alignment: TextAlignment = .leading

    @State private var width: CGFloat = 0

    init(_ text: String, _ size: CGFloat, _ weight: CGFloat = 400, tracking: CGFloat = 0,
         color: Color, height: CGFloat = 1.43, alignment: TextAlignment = .leading) {
        self.text = text; self.size = size; self.weight = weight; self.tracking = tracking
        self.color = color; self.height = height; self.alignment = alignment
    }

    var body: some View {
        Text(width > 0 ? lines(in: width) : text)
            .onepay(size, weight, tracking: tracking, color: color, height: height)
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
            .background(GeometryReader { g in Color.clear.preference(key: ParagraphWidth.self, value: g.size.width) })
            .onPreferenceChange(ParagraphWidth.self) { width = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private func lines(in width: CGFloat) -> String {
        let font = OnepayFont.uiFont(size, weight: weight)
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .tracking: OnepayFont.scaled(size) * tracking,
        ])
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        let ns = text as NSString
        var lines: [String] = []
        var start = 0
        while start < ns.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            guard count > 0 else { break }
            lines.append(ns.substring(with: NSRange(location: start, length: count))
                .trimmingCharacters(in: .whitespacesAndNewlines))
            start += count
        }
        return lines.joined(separator: "\n")
    }
}

private struct ParagraphWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// Flutter's `TextStyle.height`: each line is `height` x `size` tall, the
    /// extra split evenly above and below (`TextLeadingDistribution.even`,
    /// which the SDK's text inherits from Material 3's typography), and the
    /// line's height rounded to a whole point as Skia does.
    func lineHeight(_ height: CGFloat, size: CGFloat) -> some View {
        let scaled = OnepayFont.scaled(size)
        let natural = OnepayFont.naturalLineHeight
        let extra = (height - natural) * scaled
        // Skia rounds each line's height to a whole point but leaves the
        // baseline where the even split puts it.
        let line = (height * scaled).rounded()
        let above = extra / 2
        return lineSpacing(max(0, line - natural * scaled))
            .padding(.top, above)
            .padding(.bottom, line - natural * scaled - above)
    }
}

/// Bundle holding the SDK's images and font: SwiftPM's resource bundle, or
/// the CocoaPods resource bundle.
extension Bundle {
    static let onepay: Bundle = {
        #if SWIFT_PACKAGE
        return .module
        #else
        let host = Bundle(for: BundleToken.self)
        if let url = host.url(forResource: "OnepayIPG", withExtension: "bundle"), let bundle = Bundle(url: url) {
            return bundle
        }
        return host
        #endif
    }()
}

private final class BundleToken {}

// MARK: Motion

/// Motion constants of the Flutter SDK (`OnepayMotion`). Every animation is
/// off when the system asks for reduced motion.
struct OnepayMotion {
    let reduced: Bool

    /// `cubic-bezier(.22, 1, .36, 1)`, the single easing curve of the journey.
    static let bezier = CubicBezier(0.22, 1, 0.36, 1)

    /// The journey curve over `seconds`, after `delay`.
    func curve(_ seconds: Double, delay: Double = 0) -> Animation? {
        reduced ? nil : Animation.timingCurve(0.22, 1, 0.36, 1, duration: seconds).delay(delay)
    }

    /// Any other curve, off with reduced motion.
    func timing(_ c: CubicBezier, _ seconds: Double, delay: Double = 0) -> Animation? {
        reduced ? nil : Animation.timingCurve(c.x1, c.y1, c.x2, c.y2, duration: seconds).delay(delay)
    }

    static let sheetOpen = 0.62
    static let scrim = 0.5
    static let chipIn = 0.5
    static let chipDelay = 0.18
    static let chipPadding = 0.35
    static let rowIn = 0.45
    static func rowDelay(_ index: Int) -> Double { 0.26 + 0.06 * Double(index) }
    static let sheetHeight = 0.45
    static let screenIn = 0.34
    static let screenLift: CGFloat = 10
    static let journey = 0.5
    static let brandIn = 0.3
    static let amountRoll = 0.75
    static let strike = 0.65
    static let badgeDelay = 0.7
    static let discountPause = 0.25
    static let tickDraw = 0.5
    static let tickDelay = 0.25
    static let pop = 0.5
    static let toggle = 0.2
    static let press = 0.12
    static let fade = 0.2
}

/// A CSS / Flutter `Cubic` easing curve, evaluated for animations driven by
/// time rather than by SwiftUI (spinner, pulse).
struct CubicBezier {
    let x1: Double, y1: Double, x2: Double, y2: Double
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }

    static let ease = CubicBezier(0.25, 0.1, 0.25, 1)
    static let easeIn = CubicBezier(0.42, 0, 1, 1)
    static let easeOut = CubicBezier(0, 0, 0.58, 1)
    static let easeInOut = CubicBezier(0.42, 0, 0.58, 1)
    static let easeOutCubic = CubicBezier(0.215, 0.61, 0.355, 1)
    static let easeInCubic = CubicBezier(0.55, 0.055, 0.675, 0.19)

    /// The same curve run backwards in time (Flutter's `Curve.flipped`).
    var flipped: CubicBezier { CubicBezier(1 - x2, 1 - y2, 1 - x1, 1 - y1) }

    func callAsFunction(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        // Solve x(s) = t by bisection, then return y(s).
        var lo = 0.0, hi = 1.0, s = t
        for _ in 0..<24 {
            s = (lo + hi) / 2
            if bez(s, x1, x2) < t { lo = s } else { hi = s }
        }
        return bez(s, y1, y2)
    }

    private func bez(_ s: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - s
        return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
    }
}
