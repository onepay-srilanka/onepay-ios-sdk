import SwiftUI

/// Glyphs drawn from the canvas SVG paths, the same as the Flutter SDK's
/// `OnepayGlyph` (no SF Symbols, so both SDKs show identical icons).
enum OnepayGlyph {
    case close, back, chevron, card, lock, shield, cvv, download, tag

    /// Natural size in points.
    var size: CGSize {
        switch self {
        case .close, .back: return CGSize(width: 14, height: 14)
        case .chevron, .download: return CGSize(width: 16, height: 16)
        case .card: return CGSize(width: 24, height: 24)
        case .lock: return CGSize(width: 14, height: 16)
        case .shield: return CGSize(width: 12, height: 14)
        case .cvv: return CGSize(width: 22, height: 16)
        case .tag: return CGSize(width: 18, height: 18)
        }
    }

    fileprivate var strokeWidth: CGFloat {
        switch self {
        case .close, .back: return 1.8
        case .chevron, .card: return 1.7
        case .lock, .download: return 1.6
        case .shield: return 1.3
        case .cvv: return 1.4
        case .tag: return 1.5
        }
    }

    /// Stroked outline, in the glyph's own coordinates.
    fileprivate var stroke: Path {
        var p = Path()
        switch self {
        case .close:
            p.move(to: CGPoint(x: 2, y: 2)); p.addLine(to: CGPoint(x: 12, y: 12))
            p.move(to: CGPoint(x: 12, y: 2)); p.addLine(to: CGPoint(x: 2, y: 12))
        case .back:
            p.move(to: CGPoint(x: 9, y: 2)); p.addLine(to: CGPoint(x: 4, y: 7)); p.addLine(to: CGPoint(x: 9, y: 12))
        case .chevron:
            p.move(to: CGPoint(x: 6, y: 3)); p.addLine(to: CGPoint(x: 11, y: 8)); p.addLine(to: CGPoint(x: 6, y: 13))
        case .card:
            p.addRoundedRect(in: CGRect(x: 2.5, y: 5.5, width: 19, height: 13), cornerSize: CGSize(width: 2.5, height: 2.5))
            p.move(to: CGPoint(x: 2.5, y: 10)); p.addLine(to: CGPoint(x: 21.5, y: 10))
            p.move(to: CGPoint(x: 6, y: 14.5)); p.addLine(to: CGPoint(x: 10, y: 14.5))
        case .lock:
            p.addRoundedRect(in: CGRect(x: 1, y: 7, width: 12, height: 8), cornerSize: CGSize(width: 2, height: 2))
            p.move(to: CGPoint(x: 4, y: 7)); p.addLine(to: CGPoint(x: 4, y: 5))
            p.arc(to: CGPoint(x: 10, y: 5), radius: 3)
            p.addLine(to: CGPoint(x: 10, y: 7))
        case .shield:
            p.move(to: CGPoint(x: 6, y: 1))
            p.addLine(to: CGPoint(x: 11, y: 3))
            p.addLine(to: CGPoint(x: 11, y: 7))
            p.addCurve(to: CGPoint(x: 6, y: 13), control1: CGPoint(x: 11, y: 10), control2: CGPoint(x: 8.8, y: 12.3))
            p.addCurve(to: CGPoint(x: 1, y: 7), control1: CGPoint(x: 3.2, y: 12.3), control2: CGPoint(x: 1, y: 10))
            p.addLine(to: CGPoint(x: 1, y: 3))
            p.closeSubpath()
        case .cvv:
            p.addRoundedRect(in: CGRect(x: 1, y: 1, width: 20, height: 14), cornerSize: CGSize(width: 2, height: 2))
            p.move(to: CGPoint(x: 1, y: 5)); p.addLine(to: CGPoint(x: 21, y: 5))
        case .download:
            p.move(to: CGPoint(x: 8, y: 2)); p.addLine(to: CGPoint(x: 8, y: 10))
            p.move(to: CGPoint(x: 5, y: 7)); p.addLine(to: CGPoint(x: 8, y: 10)); p.addLine(to: CGPoint(x: 11, y: 7))
            p.move(to: CGPoint(x: 3, y: 13)); p.addLine(to: CGPoint(x: 13, y: 13))
        case .tag:
            p.move(to: CGPoint(x: 2, y: 3.5))
            p.arc(to: CGPoint(x: 3.5, y: 2), radius: 1.5)
            p.addLine(to: CGPoint(x: 8.7, y: 2))
            p.addCurve(to: CGPoint(x: 9.76, y: 2.44), control1: CGPoint(x: 9.1, y: 2), control2: CGPoint(x: 9.5, y: 2.16))
            p.addLine(to: CGPoint(x: 15.56, y: 8.24))
            p.arc(to: CGPoint(x: 15.56, y: 10.36), radius: 1.5)
            p.addLine(to: CGPoint(x: 10.36, y: 15.56))
            p.arc(to: CGPoint(x: 8.24, y: 15.56), radius: 1.5)
            p.addLine(to: CGPoint(x: 2.44, y: 9.76))
            p.arc(to: CGPoint(x: 2, y: 8.7), radius: 1.5)
            p.closeSubpath()
        }
        return p
    }

    /// Filled parts, in the glyph's own coordinates.
    fileprivate var fill: Path? {
        switch self {
        case .cvv:
            return Path(roundedRect: CGRect(x: 13, y: 8.5, width: 5, height: 3), cornerRadius: 1)
        case .tag:
            return Path(ellipseIn: CGRect(x: 5.8 - 1.2, y: 5.8 - 1.2, width: 2.4, height: 2.4))
        default:
            return nil
        }
    }
}

extension Path {
    /// Flutter's `arcToPoint` with its defaults: clockwise, the smaller arc.
    mutating func arc(to end: CGPoint, radius r: CGFloat) {
        guard let start = currentPoint else { return }
        let dx = end.x - start.x, dy = end.y - start.y
        let d = (dx * dx + dy * dy).squareRoot()
        guard d > 0 else { return }
        let h = max(0, r * r - d * d / 4).squareRoot()
        // Clockwise on screen (y down): the centre is to the right of the chord.
        let center = CGPoint(x: (start.x + end.x) / 2 - dy / d * h, y: (start.y + end.y) / 2 + dx / d * h)
        let a0 = atan2(start.y - center.y, start.x - center.x)
        var a1 = atan2(end.y - center.y, end.x - center.x)
        if a1 < a0 { a1 += 2 * .pi }
        addArc(center: center, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
    }
}

/// A decorative glyph, `width` wide (its natural width by default), hidden
/// from VoiceOver.
struct GlyphView: View {
    let glyph: OnepayGlyph
    let color: Color
    var width: CGFloat?

    init(_ glyph: OnepayGlyph, color: Color, width: CGFloat? = nil) {
        self.glyph = glyph
        self.color = color
        self.width = width
    }

    var body: some View {
        let natural = glyph.size
        let w = width ?? natural.width
        let h = w * natural.height / natural.width
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / natural.width, y: size.height / natural.height)
            ctx.stroke(glyph.stroke, with: .color(color),
                       style: StrokeStyle(lineWidth: glyph.strokeWidth, lineCap: .round, lineJoin: .round))
            if let fill = glyph.fill { ctx.fill(fill, with: .color(color)) }
        }
        .frame(width: w, height: h)
        .accessibilityHidden(true)
    }
}
