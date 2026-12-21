import Foundation

/// A square sample grid centered at the origin. Row zero is at the top.
/// Coordinates increase to the right and up, in AppKit points.
public struct FieldGrid: Sendable, Equatable {
    public let side: Int
    public let spacing: Double

    /// The length of an edge in points, independent of the display scale.
    public var extent: Double { Double(side) * spacing }

    public init(side: Int, spacing: Double = 1) throws {
        _ = try checkedArea(side)
        guard spacing.isFinite, spacing > 0, (Double(side) * spacing).isFinite else {
            throw RefractionError.invalidParameter("spacing")
        }
        self.side = side
        self.spacing = spacing
    }

    init(_ field: OpticalField) {
        side = field.side
        spacing = field.spacing
    }

    /// Returns the position at the middle of a sample, with zero-based indices.
    public func center(column: Int, row: Int) throws -> SIMD2<Double> {
        guard (0..<side).contains(column), (0..<side).contains(row) else {
            throw RefractionError.invalidParameter("sample position")
        }
        return point(column, row)
    }

    // The inverse of point(_:_:). Decimal spacing and a quarter turn can
    // put a node just across a mask edge. Use the same roundoff allowance
    // for interpolation and validation, including at the exterior centers.
    func sampleIndex(_ point: SIMD2<Double>) -> SIMD2<Double> {
        let end = Double(side - 1)
        let tolerance = 16 * max(1, end).ulp
        func snap(_ coordinate: Double) -> Double {
            // A half sample is always outside the roundoff tolerance.
            let nearest = coordinate.rounded(.toNearestOrEven)
            return abs(coordinate - nearest) <= tolerance ? nearest : coordinate
        }
        let offset = point / spacing
        return SIMD2(snap(end * 0.5 + offset.x), snap(end * 0.5 - offset.y))
    }

    func point(_ column: Int, _ row: Int) -> SIMD2<Double> {
        let mid = Double(side - 1) * 0.5
        return SIMD2(Double(column) - mid, mid - Double(row)) * spacing
    }
}

/// How the source offset changes when a shape is resized uniformly.
public enum DisplacementScaling: Sendable {
    /// Keep displacement proportional to the dimensions of the shape.
    case relativeToShape
    /// Preserve displacement in points, even when the shape changes size.
    case fixedPoints

    /// Scales the potential or its calibrated range. The gradient contributes
    /// the reciprocal of the linear scale when expressed on the new grid.
    public func scaledPotential(_ value: Double, by scale: Double) throws -> Double {
        guard value.isFinite, scale.isFinite, scale > 0 else {
            throw RefractionError.invalidParameter("uniform scale")
        }
        let result = self == .fixedPoints ? value * scale : value * scale * scale
        guard result.isFinite, value == 0 || result != 0 else {
            throw RefractionError.invalidParameter("potential scale")
        }
        return result
    }
}

/// A forward map y = Ax + t with a scalar gain and additive potential bias.
/// Columns of A are the images of the positive x and y unit vectors.
/// Offsets that sample a background are gradients. They transform by g A⁻ᵀ.
public struct FieldTransform: Sendable {
    public let xAxis, yAxis, translation: SIMD2<Double>
    public let gain, bias: Double
    /// Spectral condition number of the two-dimensional linear part.
    public let conditionNumber: Double
    private let columnX, columnY: SIMD2<Double>
    private let matrixScale, determinant: Double
    private let ordinary: Bool

    /// Accepts either orientation. Rejects a singular or unrepresentable
    /// inverse and matrices with a 2-norm condition number above 10⁸.
    public init(xAxis: SIMD2<Double>, yAxis: SIMD2<Double>,
                translation: SIMD2<Double> = .zero, gain: Double = 1, bias: Double = 0) throws {
        guard xAxis.finite, yAxis.finite, translation.finite, gain.isFinite, bias.isFinite else {
            throw RefractionError.invalidParameter("transform")
        }
        // Normalize before taking products. For a 2×2 matrix σ₁/σ₂ is
        // σ₁² / |det A|, which avoids subtracting nearly equal eigenvalues.
        let largest = max(abs(xAxis.x), abs(xAxis.y), abs(yAxis.x), abs(yAxis.y))
        guard largest > 0 else { throw RefractionError.invalidParameter("singular transform") }
        // Binary scaling preserves the bits of the two nearly parallel
        // columns. Recover the low part of the rounded cross product.
        let scale = Double(sign: .plus, exponent: largest.exponent, significand: 1)
        let u = xAxis / scale, v = yAxis / scale
        let cross = u.y * v.x
        let det = (-cross).addingProduct(u.x, v.y) + cross.addingProduct(-u.y, v.x)
        let p = u.x * u.x + u.y * u.y
        let q = v.x * v.x + v.y * v.y
        let twiceDot = 2 * (u.x * v.x + u.y * v.y)
        let condition = 0.5 * (p + q + hypot(p - q, twiceDot)) / abs(det)
        // Defer the common power of two. Forming the physical inverse
        // here can round a real, small off-axis component down to zero.
        let x = SIMD2(v.y, -v.x) / det
        let y = SIMD2(-u.y, u.x) / det
        guard condition.isFinite, condition <= 1e8,
              (x / scale).finite, (y / scale).finite else {
            throw RefractionError.invalidParameter("ill-conditioned transform")
        }
        self.xAxis = xAxis
        self.yAxis = yAxis
        self.translation = translation
        self.gain = gain
        self.bias = bias
        self.conditionNumber = condition
        matrixScale = scale
        determinant = det
        columnX = SIMD2(v.y, -u.y)
        columnY = SIMD2(-v.x, u.x)
        ordinary = Self.inRange(xAxis) && Self.inRange(yAxis) && Self.inRange(translation)
    }

    /// Scales about the origin, rotates counterclockwise in radians, then
    /// translates by a distance in points. Choose a displacement convention.
    public static func similarity(scale: Double = 1, radians: Double = 0,
                                  translation: SIMD2<Double> = .zero,
                                  preserving rule: DisplacementScaling) throws -> Self {
        let gain = try rule.scaledPotential(1, by: scale)
        guard radians.isFinite else { throw RefractionError.invalidParameter("rotation") }
        let axis = SIMD2(cos(radians), sin(radians))
        let x = axis * scale
        guard (x.x != 0 || axis.x == 0), (x.y != 0 || axis.y == 0) else {
            throw RefractionError.invalidParameter("rotation precision")
        }
        return try Self(xAxis: x, yAxis: SIMD2(-x.y, x.x), translation: translation, gain: gain)
    }

    /// Maps an output point back to the input coordinate system.
    public func sourcePoint(for output: SIMD2<Double>) throws -> SIMD2<Double> {
        guard output.finite else { throw RefractionError.invalidParameter("inverse position") }
        if ordinary, Self.inRange(output) { return inverse(horizontal(output.x), vertical(output.y)) }
        let point = inverseExtreme(output)
        guard point.finite else { throw RefractionError.invalidParameter("inverse position") }
        return point
    }

    func ordinaryGrid(_ grid: FieldGrid) -> Bool {
        ordinary && grid.spacing >= 0x1p-199 && grid.extent <= 0x1p200
    }

    // An affine pullback shares one subtraction across a row or column.
    struct Difference {
        let value, high, tail: Double

        init(_ value: Double, _ shift: Double, _ scale: Double) {
            self.value = value
            let delta = value - shift
            let sub = value - delta
            high = delta / scale
            tail = ((value - (delta + sub)) + (sub - shift)) / scale
        }
    }

    func horizontal(_ x: Double) -> Difference { Difference(x, translation.x, matrixScale) }
    func vertical(_ y: Double) -> Difference { Difference(y, translation.y, matrixScale) }

    func inverse(_ x: Difference, _ y: Difference) -> SIMD2<Double> {
        let right = columnY * y.high
        let low = (-right).addingProduct(columnY, SIMD2(repeating: y.high))
        let sum = right.addingProduct(columnX, SIMD2(repeating: x.high))
        let correction = low + (columnX * x.tail + columnY * y.tail)
        let value = sum + correction
        if (x.tail != 0 || y.tail != 0) && (abs(value.x) < 0x1p-32 * abs(right.x)
                                              || abs(value.y) < 0x1p-32 * abs(right.y)) {
            return inverseExtreme(SIMD2(x.value, y.value))
        }
        return value / determinant
    }

    /// Transports a known gradient. This is the continuous rule, before sampling.
    public func gradient(_ input: SIMD2<Double>) throws -> SIMD2<Double> {
        guard input.finite else { throw RefractionError.invalidParameter("gradient") }
        if gain == 0 { return .zero }
        let g = SIMD2(component(yAxis.y, -xAxis.y, input, gain: gain),
                      component(-yAxis.x, xAxis.x, input, gain: gain))
        guard g.finite else { throw RefractionError.invalidParameter("gradient") }
        return g
    }

    // This bound leaves room for scaling, multiplication and the low
    // part of a rounded product in the point loop. Zero is exact.
    private static func inRange(_ v: SIMD2<Double>) -> Bool {
        func ordinary(_ x: Double) -> Bool {
            x == 0 || (abs(x) >= 0x1p-200 && abs(x) <= 0x1p200)
        }
        return ordinary(v.x) && ordinary(v.y)
    }

    // Four products, each with a rounding error. This slow path also
    // covers finite input coordinates whose subtraction overflows.
    private func inverseExtreme(_ output: SIMD2<Double>) -> SIMD2<Double> {
        func axis(_ a: Double, _ b: Double) -> Double {
            var sum = ProductSum()
            sum.add(a, output.x)
            sum.add(b, output.y)
            sum.add(-a, translation.x)
            sum.add(-b, translation.y)
            guard let result = sum.leading else { return 0 }
            return Double(sign: .plus, exponent: result.power - 2 * matrixScale.exponent,
                          significand: result.value / determinant)
        }
        return SIMD2(axis(yAxis.y, -yAxis.x), axis(-xAxis.y, xAxis.x))
    }

    // Keep the gain and inverse scale out of both products. A shear
    // too small for a normalized column can matter in the result.
    private func component(_ a: Double, _ b: Double, _ p: SIMD2<Double>, gain: Double) -> Double {
        let left = a != 0 && p.x != 0, right = b != 0 && p.y != 0
        guard left || right else { return 0 }
        let i = left ? a.exponent + p.x.exponent : -4096
        let j = right ? b.exponent + p.y.exponent : -4096
        let e = max(i, j)
        let x = left ? Double(sign: a.sign == p.x.sign ? .plus : .minus,
                              exponent: i - e, significand: a.significand) : 0
        let y = right ? Double(sign: b.sign == p.y.sign ? .plus : .minus,
                               exponent: j - e, significand: b.significand) : 0
        let q = y * p.y.significand
        let low = (-q).addingProduct(y, p.y.significand)
        let n = q.addingProduct(x, p.x.significand) + low
        return Double(sign: gain.sign, exponent: e + gain.exponent - 2 * matrixScale.exponent,
                      significand: n * gain.significand / determinant)
    }
}

// Grow a short expansion from least to most significant. A pair
// of widely separated exponents must survive until all four terms
// have been added, since the leading components can still cancel.
private struct ProductSum {
    struct Part {
        let value: Double
        let power: Int

        init(_ v: Double, _ e: Int) {
            value = v.sign == .minus ? -v.significand : v.significand
            power = v == 0 ? 0 : e + v.exponent
        }
    }
    private var terms: [Part] = []
    var leading: Part? {
        guard let last = terms.last else { return nil }
        // A final cancellation can expose two adjacent components.
        var value = 0.0
        for part in terms {
            value += Double(sign: .plus, exponent: part.power - last.power, significand: part.value)
        }
        return Part(value, last.power)
    }

    mutating func add(_ a: Double, _ b: Double) {
        guard a != 0, b != 0 else { return }
        let e = a.exponent + b.exponent
        let x = a.sign == b.sign ? a.significand : -a.significand
        let y = b.significand
        let product = x * y
        insert((-product).addingProduct(x, y), e)
        insert(product, e)
    }

    private mutating func insert(_ value: Double, _ power: Int) {
        guard value != 0 else { return }
        var carry = Part(value, power)
        var n = 0
        for i in terms.indices {
            var t = terms[i]
            if carry.value == 0 { carry = t; continue }
            if t.power > carry.power || (t.power == carry.power && abs(t.value) > abs(carry.value)) {
                swap(&t, &carry)
            }
            let diff = t.power - carry.power
            if diff >= -54 {
                let x = Double(sign: .plus, exponent: diff, significand: t.value)
                let total = carry.value + x
                t = Part((carry.value - total) + x, carry.power)
                carry = Part(total, carry.power)
            }
            if t.value != 0 {
                terms[n] = t
                n += 1
            }
        }
        terms.removeLast(terms.count - n)
        if carry.value != 0 { terms.append(carry) }
    }
}

extension SIMD2 where Scalar == Double {
    var finite: Bool { x.isFinite && y.isFinite }
}
