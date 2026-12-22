import OnepayCore
import SwiftUI

// MARK: Entrance

/// Fade + lift (+ optional scale) played once when the view appears, after an
/// optional delay. The Flutter SDK's `Entrance`: the canvas `rowIn`, `chipIn`,
/// `screenIn`, `pop` and `brandIn` keyframes.
struct Entrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let duration: Double
    var delay: Double = 0
    /// Starting vertical offset in points (positive = below).
    var dy: CGFloat = 0
    var fromScale: CGFloat = 1
    var curve = OnepayMotion.bezier

    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .modifier(EntranceFrame(progress: shown || reduceMotion ? 1 : 0, dy: dy, fromScale: fromScale))
            .onAppear {
                guard !shown else { return }
                if reduceMotion { shown = true; return }
                withAnimation(.timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration).delay(delay)) {
                    shown = true
                }
            }
    }
}

/// One frame of an entrance at `progress` (0 to 1). Animatable, so SwiftUI
/// works out every frame itself and UIKit-backed content (scroll views, text
/// fields, web views) moves in step with the rest; see `FrameOffset`.
private struct EntranceFrame: ViewModifier, Animatable {
    var progress: CGFloat
    let dy: CGFloat
    let fromScale: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(fromScale + (1 - fromScale) * progress)
            .offset(y: dy * (1 - progress))
            // Faded as one layer, like Flutter's FadeTransition.
            .compositingGroup()
            .opacity(Double(progress))
    }
}

/// A vertical offset that SwiftUI recomputes on every frame of its animation.
/// A plain animated `.offset` gives each UIKit-backed view inside it (the
/// `ScrollView` of every step, text fields, the web view) its own Core
/// Animation copy of the animation, which runs ahead of the SwiftUI-drawn
/// views around it: the content then slides over its neighbours. Flutter
/// moves the whole subtree as one, and so does this.
struct FrameOffset: ViewModifier, Animatable {
    var y: CGFloat

    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }

    func body(content: Content) -> some View {
        content.offset(y: y)
    }
}

extension View {
    func entrance(_ duration: Double, delay: Double = 0, dy: CGFloat = 0, fromScale: CGFloat = 1) -> some View {
        modifier(Entrance(duration: duration, delay: delay, dy: dy, fromScale: fromScale))
    }

    /// A whole step: fade + 10 pt lift over 340 ms.
    func screenIn() -> some View {
        entrance(OnepayMotion.screenIn, dy: OnepayMotion.screenLift)
    }

    /// Rows of a list, 60 ms apart, from 260 ms after the step appears.
    func staggerRow(_ index: Int) -> some View {
        entrance(OnepayMotion.rowIn, delay: OnepayMotion.rowDelay(index), dy: 14)
    }

    /// The success and failure cards: scale .7 -> 1.
    func pop() -> some View {
        entrance(OnepayMotion.pop, fromScale: 0.7)
    }

    /// Card brand, badges and marks: scale .6 -> 1.
    func brandIn(delay: Double = 0) -> some View {
        entrance(OnepayMotion.brandIn, delay: delay, fromScale: 0.6)
    }
}

// MARK: Press feedback

/// Scales the label while pressed (`Pressable` in the Flutter SDK).
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scale: CGFloat = 0.985

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : .timingCurve(0, 0, 0.58, 1, duration: OnepayMotion.press),
                       value: configuration.isPressed)
    }
}

// MARK: Spinner

/// The rotating ring of the processing and wallet-wait screens: a quarter arc
/// in leaf over a track in line, one turn a second.
struct OnepaySpinner: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: CGFloat
    let stroke: CGFloat

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let turns = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            Canvas { ctx, canvas in
                let r = (canvas.width - stroke) / 2
                let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                let style = StrokeStyle(lineWidth: stroke, lineCap: .butt)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(t.line), style: style)
                var arc = Path()
                let start = -Double.pi / 2 + turns * 2 * .pi
                arc.addArc(center: c, radius: r, startAngle: .radians(start), endAngle: .radians(start + .pi / 2), clockwise: false)
                ctx.stroke(arc, with: .color(t.leaf), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: Pulse

/// Opacity pulse (1 -> .45 -> 1 over 1.6 s) for the wallet countdown.
struct Pulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 0.8
            let t = phase < 1 ? phase : 2 - phase
            content.opacity(reduceMotion ? 1 : 1 - 0.55 * CubicBezier.easeInOut(t))
        }
    }
}

// MARK: Shimmer

/// Placeholder bar with the canvas shimmer (line2 -> line -> line2 sweep,
/// 1.4 s), `widthFactor` of the available width.
struct ShimmerBox: View {
    @Environment(\.onepayTheme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var height: CGFloat
    var widthFactor: CGFloat = 1
    var radius: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let p = reduceMotion ? 1 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                // background-position 100% -> 0 over a 400% wide gradient.
                let startX = -3 * (1 - p)
                RoundedRectangle(cornerRadius: radius)
                    .fill(LinearGradient(
                        stops: [
                            .init(color: t.line2, location: 0), .init(color: t.line2, location: 0.25),
                            .init(color: t.line, location: 0.5),
                            .init(color: t.line2, location: 0.75), .init(color: t.line2, location: 1),
                        ],
                        startPoint: UnitPoint(x: startX, y: 0.5),
                        endPoint: UnitPoint(x: startX + 4, y: 0.5)
                    ))
            }
            .frame(width: geo.size.width * widthFactor, height: height)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: Tick

/// A check mark (or an X) whose stroke draws in: 500 ms after a 250 ms pause.
struct AnimatedTick: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var size: CGFloat = 24
    var color: Color = .white
    var cross = false
    @State private var progress: CGFloat = 0

    var body: some View {
        let box: CGFloat = cross ? 22 : 24
        let scale = size / box
        let style = StrokeStyle(lineWidth: 2.6 * scale, lineCap: .round, lineJoin: .round)
        ZStack {
            if cross {
                Segment(points: [CGPoint(x: 6, y: 6), CGPoint(x: 16, y: 16)], scale: scale).trim(from: 0, to: progress).stroke(color, style: style)
                Segment(points: [CGPoint(x: 16, y: 6), CGPoint(x: 6, y: 16)], scale: scale).trim(from: 0, to: progress).stroke(color, style: style)
            } else {
                Segment(points: [CGPoint(x: 5, y: 12.5), CGPoint(x: 9.5, y: 17), CGPoint(x: 19, y: 7.5)], scale: scale)
                    .trim(from: 0, to: progress).stroke(color, style: style)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            if reduceMotion { progress = 1; return }
            withAnimation(.timingCurve(0, 0, 0.58, 1, duration: OnepayMotion.tickDraw).delay(OnepayMotion.tickDelay)) {
                progress = 1
            }
        }
    }

    private struct Segment: Shape {
        let points: [CGPoint]
        let scale: CGFloat
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.addLines(points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
            return p
        }
    }
}

// MARK: Discount motion

/// Text whose strike line draws across it, 400 ms after a 250 ms pause.
struct StrikeText: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    let size: CGFloat
    let color: Color
    var height: CGFloat = 1.43
    @State private var progress: CGFloat = 0

    var body: some View {
        Text(text).onepay(size, color: color, height: height).lineLimit(1).fixedSize()
            .overlay(GeometryReader { geo in
                Rectangle().fill(color)
                    .frame(width: geo.size.width * progress, height: 1.5)
                    .offset(y: geo.size.height * 0.54)
            }, alignment: .topLeading)
            .onAppear {
                if reduceMotion { progress = 1; return }
                let pause = OnepayMotion.discountPause
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: OnepayMotion.strike - pause).delay(pause)) {
                    progress = 1
                }
            }
    }
}

/// The total, counting from its old value to the new one when it changes
/// (500 ms after a 250 ms pause).
struct RollingAmount: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let amountMinor: Int
    let currency: String
    let size: CGFloat
    let weight: CGFloat
    var tracking: CGFloat = 0
    let color: Color
    var height: CGFloat = 1.43
    @State private var shown: Double?

    var body: some View {
        RollingNumber(value: shown ?? Double(amountMinor), currency: currency, size: size, weight: weight,
                      tracking: tracking, color: color, height: height)
            .onAppear { shown = Double(amountMinor) }
            .onChange(of: amountMinor) { new in
                if reduceMotion { shown = Double(new); return }
                let pause = OnepayMotion.discountPause
                withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: OnepayMotion.amountRoll - pause).delay(pause)) {
                    shown = Double(new)
                }
            }
    }
}

private struct RollingNumber: View, Animatable {
    var value: Double
    let currency: String
    let size: CGFloat
    let weight: CGFloat
    let tracking: CGFloat
    let color: Color
    let height: CGFloat

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(formatMoney(Int(value.rounded()), currency: currency))
            .onepay(size, weight, tracking: tracking, color: color, height: height)
            .lineLimit(1)
    }
}
