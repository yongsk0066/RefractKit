import Foundation

/// Validation helper for the coverage channel. Product constructors sample
/// centers. Integrating an aperture over a square is a different operation.
struct CellIntegral {
    private let halfExtent: SIMD2<Double>
    private let core: SIMD2<Double>
    private let radius: Double

    init(size: SIMD2<Double>, cornerRadius: Double) {
        halfExtent = size * 0.5
        radius = cornerRadius
        precondition(size.x > 0 && size.y > 0 && radius >= 0 && radius <= min(halfExtent.x, halfExtent.y))
        core = halfExtent - SIMD2(repeating: radius)
    }

    struct Bracket {
        var low = 0.0, high = 0.0
        var visits = 1
        var value: Double { (low + high) / 2 }
    }

    func measure(at offset: SIMD2<Double>, spacing: Double, maximumDepth: Int = 9) -> Bracket {
        precondition(spacing.isFinite && spacing > 0 && (0...10).contains(maximumDepth))
        // Early exit is valid only for a whole pixel. Matching codes on
        // separate sub-squares need not round to that code on average.
        var visits = 0
        var cell = Bracket()
        for depth in 0...maximumDepth {
            cell = split(offset, half: spacing / 2, left: depth)
            visits += cell.visits
            if (cell.low * 255).rounded() == (cell.high * 255).rounded() { break }
        }
        cell.visits = visits
        return cell
    }

    // Fraction of a square below n dot p = t, with the two projected
    // half-widths sorted. The sum of two uniform coordinates has a
    // trapezoidal density, triangular when both widths agree.
    private func fraction(_ t: Double, _ x: Double, _ y: Double) -> Double {
        let a = max(x, y), b = min(x, y)
        if t <= -(a + b) { return 0 }
        if t >= a + b { return 1 }
        if abs(t) <= a - b || b == 0 { return 0.5 + 0.5 * t / a }
        let edge = a + b - abs(t)
        let tail = 0.125 * (edge / a) * (edge / b)
        return t < 0 ? tail : 1 - tail
    }

    private func split(_ p: SIMD2<Double>, half h: Double, left: Int) -> Bracket {
        let ax = abs(p.x), ay = abs(p.y)
        if radius == 0 || ax + h <= core.x || ay + h <= core.y {
            func span(_ value: Double, _ a: Double) -> Double {
                max(0, min(value + h, a) - max(value - h, -a)) / (2 * h)
            }
            let v = min(1, span(ax, halfExtent.x) * span(ay, halfExtent.y))
            return Bracket(low: v, high: v)
        }
        let x = max(0, ax - core.x), y = max(0, ay - core.y)
        let length = hypot(x, y)
        let d = radius - length
        let diagonal = h * Double(2).squareRoot()
        if d >= diagonal { return Bracket(low: 1, high: 1) }
        if d <= -diagonal { return Bracket() }

        // The rounded box is a rectangle plus a disk. A support line
        // at the nearest arc gives an upper bound. A parallel chord
        // inside that disk gives a lower bound over this square.
        var a = 0.0, b = 1.0
        if length > 0 {
            let u = h * (x / length), v = h * (y / length)
            let reach = u + v
            b = fraction(d, u, v)
            if reach < radius {
                let z = sqrt((radius - reach) * (radius + reach))
                if length - reach >= -z {
                    let sag = reach * (reach / (radius + z))
                    a = fraction(d - sag, u, v)
                }
            }
        }
        if left == 0 || a == b {
            return Bracket(low: a, high: b)
        }
        let step = h / 2
        var result = Bracket()
        for dy in [-step, step] {
            for dx in [-step, step] {
                let sub = split(p + SIMD2(dx, dy), half: step, left: left - 1)
                result.low += sub.low * 0.25
                result.high += sub.high * 0.25
                result.visits += sub.visits
            }
        }
        return result
    }
}
