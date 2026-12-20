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
            let nearest = coordinate.rounded()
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
    private let rowX, rowY: SIMD2<Double>
    private let matrixScale: Double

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
        rowX = x
        rowY = y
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
        let d = (output - translation) / matrixScale
        let point = SIMD2(rowX.x * d.x + rowX.y * d.y, rowY.x * d.x + rowY.y * d.y)
        guard point.finite else { throw RefractionError.invalidParameter("inverse position") }
        return point
    }

    /// Transports a known gradient. This is the continuous rule, before sampling.
    public func gradient(_ input: SIMD2<Double>) throws -> SIMD2<Double> {
        guard input.finite else { throw RefractionError.invalidParameter("gradient") }
        if gain == 0 { return .zero }
        // Sum the products in a common binary exponent, then apply
        // the gain. A single scale for both rows can erase a small tilt
        // that is still representable after multiplication by the input.
        func component(_ a: Double, _ b: Double) -> Double {
            let x = input.x, y = input.y
            let left = a != 0 && x != 0, right = b != 0 && y != 0
            guard left || right else { return 0 }
            let e1 = left ? a.exponent + x.exponent : -4096
            let e2 = right ? b.exponent + y.exponent : -4096
            let common = max(e1, e2)
            func term(_ coefficient: Double, _ value: Double, _ power: Int) -> Double {
                guard power > -4096 else { return 0 }
                return Double(sign: coefficient.sign == value.sign ? .plus : .minus,
                              exponent: power - common,
                              significand: coefficient.significand * value.significand)
            }
            let sum = term(a, x, e1) + term(b, y, e2)
            return Double(sign: gain.sign, exponent: common + gain.exponent - matrixScale.exponent,
                          significand: gain.significand * sum)
        }
        let g = SIMD2(component(rowX.x, rowY.x), component(rowX.y, rowY.y))
        guard g.finite else { throw RefractionError.invalidParameter("gradient") }
        return g
    }
}

extension SIMD2 where Scalar == Double {
    var finite: Bool { x.isFinite && y.isFinite }
}
