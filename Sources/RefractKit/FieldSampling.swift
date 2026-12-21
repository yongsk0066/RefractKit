import Foundation

extension OpticalField {
    /// How to extend the source beyond the rectangle of its sample centers.
    public enum Boundary: Sendable {
        /// Stop at the first point that requires extrapolation.
        case reject
        /// Repeat both the nearest potential and the nearest coverage.
        case clamp
        /// Hold the nearest potential but close the aperture outside the grid.
        case hide
        /// Use a constant input potential and zero coverage outside the grid.
        /// A jump at the boundary can introduce a large displacement.
        case constant(Double)
    }

    /// The field's material coordinates. Display pixels do not enter this grid.
    public var grid: FieldGrid { FieldGrid(self) }

    /// Samples the input potential and coverage separately by bilinear
    /// interpolation. Gain and bias apply only to the potential. The returned
    /// field uses the output grid, or the receiver's grid if omitted.
    public func pullback(by transform: FieldTransform, on output: FieldGrid? = nil,
                         boundary: Boundary) throws -> Self {
        if case .constant(let height) = boundary, !height.isFinite {
            throw RefractionError.invalidParameter("exterior potential")
        }
        let target = output ?? grid
        if target == grid, transform.xAxis == SIMD2(1, 0), transform.yAxis == SIMD2(0, 1),
           transform.translation == .zero, transform.gain == 1, transform.bias == 0 {
            return self
        }
        let limit = Double(side - 1)
        let source = grid
        let count = target.side * target.side
        var values = [Double](repeating: 0, count: count)
        var aperture = values
        let ordinary = transform.ordinaryGrid(target)
        let columns = ordinary ? (0..<target.side).map { transform.horizontal(target.point($0, 0).x) } : []
        for row in 0..<target.side {
            let offset = ordinary ? transform.vertical(target.point(0, row).y) : nil
            for column in 0..<target.side {
                let i = row * target.side + column
                let point: SIMD2<Double>
                if let offset {
                    point = transform.inverse(columns[column], offset)
                } else {
                    point = try transform.sourcePoint(for: target.point(column, row))
                }
                let p = source.sampleIndex(point)
                guard p.finite else { throw RefractionError.invalidSample("coordinates", index: i) }
                var a = p.x, b = p.y
                var hidden = false
                if a < 0 || a > limit || b < 0 || b > limit {
                    switch boundary {
                    case .reject:
                        throw RefractionError.outsideRange(index: i)
                    case .clamp:
                        break
                    case .hide:
                        hidden = true
                    case .constant(let exterior):
                        values[i] = transform.bias.addingProduct(transform.gain, exterior)
                        continue
                    }
                    a = min(limit, max(0, a))
                    b = min(limit, max(0, b))
                }
                let x = Int(a), y = Int(b)
                let u = a - Double(x), v = b - Double(y)
                let top = y * side
                let bottom = min(y + 1, side - 1) * side
                let right = min(x + 1, side - 1)
                func sample(_ data: [Double]) -> Double {
                    let h = (1 - u) * data[top + x] + u * data[top + right]
                    let l = (1 - u) * data[bottom + x] + u * data[bottom + right]
                    return (1 - v) * h + v * l
                }
                values[i] = transform.bias.addingProduct(transform.gain, sample(potential))
                if !hidden { aperture[i] = sample(coverage) }
            }
        }
        return try Self(side: target.side, spacing: target.spacing, potential: values, coverage: aperture)
    }

    /// Adds a constant multiple of a potential on the same grid. The receiver's
    /// aperture stays in effect unless a replacement is supplied. This describes
    /// one source lookup, not a sequence of two lookups.
    public func addingPotential(of other: Self, weight: Double = 1,
                                coverage aperture: [Double]? = nil) throws -> Self {
        guard grid == other.grid, weight.isFinite else {
            throw RefractionError.invalidParameter("grid or weight")
        }
        if let aperture { try checkCount("coverage", aperture.count, potential.count) }
        var values = potential
        for i in values.indices { values[i].addProduct(weight, other.potential[i]) }
        return try Self(side: side, spacing: spacing, potential: values, coverage: aperture ?? coverage)
    }
}

extension Lens {
    /// Computes signed distances in points, positive inside the rounded
    /// rectangle. Pass the result to `bezel` to build a shaped aperture.
    public static func roundedRectangle(on grid: FieldGrid, size: SIMD2<Double>, cornerRadius: Double,
                                        center: SIMD2<Double> = .zero) throws -> [Double] {
        guard center.finite, size.finite, size.x > 0, size.y > 0, cornerRadius.isFinite,
              cornerRadius >= 0, cornerRadius <= 0.5 * min(size.x, size.y) else {
            throw RefractionError.invalidParameter("rounded rectangle")
        }
        let inset = size * 0.5 - SIMD2(repeating: cornerRadius)
        return try (0..<(grid.side * grid.side)).map { i in
            let point = grid.point(i % grid.side, i / grid.side) - center
            let q = SIMD2(abs(point.x), abs(point.y)) - inset
            let d = cornerRadius - hypot(max(q.x, 0), max(q.y, 0)) - min(max(q.x, q.y), 0)
            guard d.isFinite else { throw RefractionError.invalidSample("distance", index: i) }
            return d
        }
    }
}
