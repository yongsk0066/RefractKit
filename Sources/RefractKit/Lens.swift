import Foundation

/// Constructors for static fields. Distances, radii and heights use points.
public enum Lens {
    /// Applies the thin-lens approximation φ = D (n − 1) h to linear heights.
    public static func heightMap(side: Int, spacing: Double = 1, heights: [Double],
                                 coverage: [Double], distance: Double, index: Double) throws -> OpticalField {
        let count = try checkedArea(side)
        try checkCount("heights", heights.count, count)
        let factor = try OpticalFactor(distance, index)
        let potential = try heights.enumerated().map { i, height in
            guard height.isFinite else { throw RefractionError.invalidSample("heights", index: i) }
            return factor.apply(height)
        }
        return try OpticalField(side: side, spacing: spacing, potential: potential, coverage: coverage)
    }

    // A subnormal D (n - 1) can still produce a normal potential.
    // Preserve the ordinary multiplication order and the original domain
    // checks. For the small branch, combine exponents before rounding.
    private struct OpticalFactor {
        let value, mantissa: Double
        let power: Int
        let rescale: Bool

        init(_ distance: Double, _ index: Double) throws {
            let contrast = index - 1
            value = distance * contrast
            guard distance.isFinite, distance >= 0, index.isFinite, index > 0, value.isFinite else {
                throw RefractionError.invalidParameter("distance or index")
            }
            rescale = !value.isNormal && distance != 0 && contrast != 0
            if rescale {
                power = distance.exponent + contrast.exponent
                mantissa = distance.significand * contrast.significand
            } else {
                power = value.exponent
                mantissa = value.significand
            }
        }

        func apply(_ h: Double) -> Double {
            guard rescale && h != 0 else { return value * h }
            return Double(sign: value.sign == h.sign ? .plus : .minus,
                          exponent: power + h.exponent, significand: mantissa * h.significand)
        }

        func profile(_ height: Double, _ t: Double) -> Double {
            let end = 10 + t * (6 * t - 15)
            let head = height * t * t * t
            if head.isNormal || height == 0 || t == 0 || mantissa == 0 {
                return apply(head * end)
            }
            // Even with normal inputs, h t³ can fall below the range of
            // Double before the distance amplifies it again.
            let u = t.significand
            let k = mantissa * height.significand * u * u * u * end
            return Double(sign: value.sign == height.sign ? .plus : .minus,
                          exponent: power + height.exponent + 3 * t.exponent, significand: k)
        }
    }

    /// Builds a cap with zero height at the edge of its circular aperture.
    /// The radius of the sphere must exceed the radius of the aperture.
    public static func sphericalCap(side: Int, spacing: Double = 1, radius: Double,
                                    aperture: Double, distance: Double, index: Double) throws -> OpticalField {
        let count = try checkedArea(side)
        guard radius.isFinite, aperture.isFinite, aperture > 0, aperture < radius,
              (Double(side) * spacing).isFinite, spacing > 0 else {
            throw RefractionError.invalidParameter("cap geometry")
        }
        let factor = try OpticalFactor(distance, index)
        var potential = [Double](repeating: 0, count: count)
        var coverage = potential
        // Preserve the calibrated arithmetic in its normal range. If
        // lengths squared would be subnormal, work in units of the sphere
        // radius and restore the physical scale after taking the roots.
        // The sagitta can be subnormal even when both squares are normal.
        // Include the smallest resolvable gap at the aperture in the bound.
        let minProduct = (0.25 * Double.ulpOfOne * aperture) * aperture
        // Dividing a subnormal product by a small radius can produce a
        // normal number without recovering the bits lost in the product.
        let ordinary = minProduct.isNormal && (minProduct / radius).isNormal
            && ((radius - aperture) * radius).isNormal && (radius * radius).isFinite
        let unit = ordinary ? 1.0 : radius
        let sphere = radius / unit
        let edge = aperture / unit
        let rim = sqrt(((radius - aperture) / unit) * (sphere + edge))
        for i in 0..<count {
            let x = (Double(i % side) + 0.5 - Double(side) / 2) * spacing
            let y = (Double(i / side) + 0.5 - Double(side) / 2) * spacing
            let r = hypot(x, y)
            guard r <= aperture else { continue }
            let radial = r / unit
            let z = sqrt(((radius - r) / unit) * (sphere + radial))
            // Rationalize the difference of roots for a shallow cap.
            if ordinary {
                potential[i] = factor.apply((edge - radial) * (edge + radial) / (z + rim))
            } else if r < aperture && factor.mantissa != 0 {
                // Use the original length difference. Even the square
                // of a representable aperture can underflow to zero.
                let gap = aperture - r
                let exponent = factor.power + gap.exponent + aperture.exponent - radius.exponent
                let numerator = factor.mantissa * gap.significand * aperture.significand
                let h = numerator * (1 + r / aperture) / (radius.significand * (z + rim))
                potential[i] = Double(sign: factor.value.sign, exponent: exponent, significand: h)
            }
            coverage[i] = 1
        }
        return try OpticalField(side: side, spacing: spacing, potential: potential, coverage: coverage)
    }

    /// Builds a quintic edge profile from a signed distance that is positive inside.
    public static func bezel(side: Int, spacing: Double = 1, signedDistance: [Double],
                             width: Double, height: Double, distance: Double, index: Double) throws -> OpticalField {
        let count = try checkedArea(side)
        try checkCount("signedDistance", signedDistance.count, count)
        guard width > 0, width.isFinite, height.isFinite else {
            throw RefractionError.invalidParameter("bezel geometry")
        }
        let factor = try OpticalFactor(distance, index)
        var potential = [Double](repeating: 0, count: count)
        var coverage = potential
        for (i, d) in signedDistance.enumerated() {
            guard d.isFinite else { throw RefractionError.invalidSample("signedDistance", index: i) }
            guard d > 0 else { continue }
            let u = min(1, d / width)
            potential[i] = factor.profile(height, u)
            coverage[i] = 1
        }
        return try OpticalField(side: side, spacing: spacing, potential: potential, coverage: coverage)
    }
}
