import Foundation

/// Absolute errors in points, or in the units stated by the enclosing report.
/// RMS uses the specified weights. The percentile is an unweighted nearest rank.
/// Reports use nil when there are no observations.
public struct ErrorSummary: Sendable {
    public let count: Int
    public let rms, p95, maximum: Double

    init(count: Int, rms: Double, p95: Double, maximum: Double) {
        self.count = count
        self.rms = rms
        self.p95 = p95
        self.maximum = maximum
    }

    init?(_ errors: [Double]) throws {
        guard !errors.isEmpty else { return nil }
        guard errors.allSatisfy(\.isFinite) else { throw RefractionError.invalidParameter("error range") }
        let sorted = errors.sorted()
        let n = sorted.count
        let scale = sorted[n - 1]
        let squares = scale == 0 ? 0 : errors.reduce(0.0) { total, value in
            let v = value / scale
            return total + v * v
        }
        self.init(count: n, rms: scale * sqrt(squares / Double(n)),
                  p95: sorted[(95 * n - 1) / 100], maximum: scale)
    }
}

/// A source offset at a material point. Both vectors use points and positive y up.
/// Supply independent samples here to validate a fit without training on them.
public struct OffsetSample: Sendable {
    public let point, offset: SIMD2<Double>

    public init(point: SIMD2<Double>, offset: SIMD2<Double>) {
        self.point = point
        self.offset = offset
    }
}

/// Pointwise, unweighted errors. A sample can contribute to one axis without
/// identifying the other. Vector errors require both components.
public struct OffsetErrors: Sendable {
    public let requested: Int
    public let horizontal, vertical, vector: ErrorSummary?
    public var missingVectors: Int { requested - (vector?.count ?? 0) }
}

struct OffsetAccumulator {
    private var x = [Double](), y = [Double](), distances = [Double]()

    mutating func add(_ horizontal: Double?, _ vertical: Double?, target: SIMD2<Double>) {
        if let horizontal { x.append(abs(horizontal - target.x)) }
        if let vertical { y.append(abs(vertical - target.y)) }
        if let horizontal, let vertical {
            distances.append(hypot(horizontal - target.x, vertical - target.y))
        }
    }

    func summary(requested: Int) throws -> OffsetErrors {
        try OffsetErrors(requested: requested, horizontal: ErrorSummary(x),
                         vertical: ErrorSummary(y), vector: ErrorSummary(distances))
    }
}

/// Finite differences only use neighbors in the measured domain.
struct OffsetProbe {
    let field: OpticalField
    let valid: [Bool]

    func difference(at i: Int, vertical: Bool) -> Double? {
        guard valid[i] else { return nil }
        let side = field.side
        let coordinate = vertical ? side - 1 - i / side : i % side
        let step = vertical ? -side : 1
        let low = coordinate > 0 && valid[i - step] ? i - step : i
        let high = coordinate < side - 1 && valid[i + step] ? i + step : i
        guard low != high else { return nil }
        let span = low != i && high != i ? 2 * field.spacing : field.spacing
        let a = field.potential[high], b = field.potential[low]
        let delta = a - b
        if delta.isFinite || span <= 1 { return delta / span }
        // Opposite signs can overflow the numerator even if the
        // difference in units of the sample spacing is representable.
        return (0.5 * a - 0.5 * b) / (0.5 * span)
    }

    // Interpolate the estimated gradients, not the mask or the errors.
    private func interpolate(at p: SIMD2<Double>, vertical: Bool) -> Double? {
        let side = field.side
        let end = Double(side - 1)
        let index = field.grid.sampleIndex(p)
        let x = index.x, y = index.y
        guard (0...end).contains(x), (0...end).contains(y) else { return nil }
        let col = Int(x), row = Int(y)
        var value = 0.0
        for b in 0...1 {
            let dy = b == 0 ? 1 - (y - Double(row)) : y - Double(row)
            for a in 0...1 {
                let dx = a == 0 ? 1 - (x - Double(col)) : x - Double(col)
                guard dx > 0, dy > 0 else { continue }
                let i = (row + b) * side + col + a
                guard let d = difference(at: i, vertical: vertical) else { return nil }
                value += d * dx * dy
            }
        }
        return value
    }

    func compare(_ samples: [OffsetSample]) throws -> OffsetErrors {
        var errors = OffsetAccumulator()
        for (i, s) in samples.enumerated() {
            guard s.point.finite, s.offset.finite else {
                throw RefractionError.invalidSample("validation", index: i)
            }
            errors.add(interpolate(at: s.point, vertical: false),
                       interpolate(at: s.point, vertical: true), target: s.offset)
        }
        return try errors.summary(requested: samples.count)
    }
}

extension OpticalField {
    /// Tests a field against independent source offsets. At each covered
    /// center, use a centered difference or a one-sided boundary difference.
    /// Between centers, interpolate an axis only if all contributors have it.
    public func compareOffsets(_ samples: [OffsetSample]) throws -> OffsetErrors {
        try OffsetProbe(field: self, valid: coverage.map { $0 > 0 }).compare(samples)
    }
}
