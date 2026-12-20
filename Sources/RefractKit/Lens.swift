import Foundation

/// Constructors for static fields. Distances, radii and heights use points.
public enum Lens {
    /// Applies the thin-lens approximation φ = D (n − 1) h to linear heights.
    public static func heightMap(side: Int, spacing: Double = 1, heights: [Double],
                                 coverage: [Double], distance: Double, index: Double) throws -> OpticalField {
        let count = try checkedArea(side)
        try checkCount("heights", heights.count, count)
        let factor = try opticalFactor(distance, index)
        let potential = try heights.enumerated().map { i, height in
            guard height.isFinite else { throw RefractionError.invalidSample("heights", index: i) }
            return factor * height
        }
        return try OpticalField(side: side, spacing: spacing, potential: potential, coverage: coverage)
    }

    private static func opticalFactor(_ distance: Double, _ index: Double) throws -> Double {
        let factor = distance * (index - 1)
        guard distance.isFinite, distance >= 0, index.isFinite, index > 0, factor.isFinite else {
            throw RefractionError.invalidParameter("distance or index")
        }
        return factor
    }

    /// Builds a cap with zero height at the edge of its circular aperture.
    /// The radius of the sphere must exceed the radius of the aperture.
    public static func sphericalCap(side: Int, spacing: Double = 1, radius: Double,
                                    aperture: Double, distance: Double, index: Double) throws -> OpticalField {
        let count = try checkedArea(side)
        guard radius.isFinite, aperture.isFinite, aperture > 0, aperture < radius,
              (radius * radius).isFinite, (Double(side) * spacing).isFinite, spacing > 0 else {
            throw RefractionError.invalidParameter("cap geometry")
        }
        let factor = try opticalFactor(distance, index)
        var potential = [Double](repeating: 0, count: count)
        var coverage = potential
        let rim = sqrt((radius - aperture) * (radius + aperture))
        for i in 0..<count {
            let x = (Double(i % side) + 0.5 - Double(side) / 2) * spacing
            let y = (Double(i / side) + 0.5 - Double(side) / 2) * spacing
            let r = hypot(x, y)
            guard r <= aperture else { continue }
            let z = sqrt((radius - r) * (radius + r))
            // Rationalize the difference of roots for a shallow cap.
            potential[i] = factor * ((aperture - r) * (aperture + r) / (z + rim))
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
        let factor = try opticalFactor(distance, index)
        var potential = [Double](repeating: 0, count: count)
        var coverage = potential
        for (i, d) in signedDistance.enumerated() {
            guard d.isFinite else { throw RefractionError.invalidSample("signedDistance", index: i) }
            guard d > 0 else { continue }
            let u = min(1, d / width)
            potential[i] = factor * (height * u * u * u * (10 + u * (6 * u - 15)))
            coverage[i] = 1
        }
        return try OpticalField(side: side, spacing: spacing, potential: potential, coverage: coverage)
    }
}
