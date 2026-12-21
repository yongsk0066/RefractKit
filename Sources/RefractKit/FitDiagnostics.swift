import Foundation

/// Opt-in diagnostics for fitting a potential to a sampled displacement.
/// The solver can converge while the requested field still has curl.
public struct FitDiagnostics: Sendable {
    public enum Status: Sendable, Equatable {
        case converged
        case noEdges
        case iterationLimit
    }

    public let status: Status
    public let iterations: Int
    /// Norm of the normalized, pinned equations. No equations yields nil.
    public let residualNorm: Double?
    public let topology: FitTopology
    /// Available only after convergence on at least one measured edge.
    public let fit: DisplacementFit?
    /// The same weighted RMS and unweighted ranks as `DisplacementFit`.
    public let edge: ErrorSummary?
    /// Unweighted errors, grouped by the direction of the grid edge.
    public let horizontalEdges, verticalEdges: ErrorSummary?
    /// Requested vertices include covered samples with zero confidence.
    public let points: OffsetErrors
    /// Independent observations. These never enter the solve.
    public let validation: OffsetErrors
}

extension Lens {
    /// Runs the existing gradient fit once and inspects its measurements.
    ///
    /// This offline operation visits every face and estimates gradients at
    /// sample centers. Only measured neighbors enter finite differences.
    /// If no edge is observed or the iteration budget runs out, the report
    /// still contains topology and circulation but offers no fitted field.
    public static func analyzeFit(side: Int, spacing: Double = 1, offsets: [SIMD2<Double>],
                                  coverage: [Double], confidence: [Double]? = nil,
                                  iterationLimit: Int? = nil,
                                  validation: [OffsetSample] = []) throws -> FitDiagnostics {
        let grid = try FieldGrid(side: side, spacing: spacing)
        for (i, s) in validation.enumerated() where !s.point.finite || !s.offset.finite {
            throw RefractionError.invalidSample("validation", index: i)
        }
        let fit: DisplacementFit?
        let iterations: Int
        let residual: Double?
        do {
            let solution = try Self.fit(side: side, spacing: spacing, offsets: offsets,
                                        coverage: coverage, confidence: confidence,
                                        iterationLimit: iterationLimit)
            fit = solution.edges > 0 ? solution : nil
            iterations = solution.iterations
            residual = fit?.residualNorm
        } catch RefractionError.emptyDomain {
            fit = nil
            iterations = 0
            residual = nil
        } catch RefractionError.didNotConverge(let count, let norm) {
            fit = nil
            iterations = count
            residual = norm
        }
        let valid = coverage.indices.map { coverage[$0] > 0 && (confidence?[$0] ?? 1) > 0 }
        let graph = try FaceWalk(grid: grid, offsets: offsets, valid: valid).analyze()
        var errors = OffsetAccumulator()
        var dx = [Double](), dy = [Double]()
        var tested = try OffsetAccumulator().summary(requested: validation.count)
        let requested = coverage.lazy.filter { $0 > 0 }.count
        if let fit {
            let probe = OffsetProbe(field: fit.field, valid: valid)
            let potential = fit.field.potential
            func error(_ i: Int, _ j: Int, _ axis: Int) -> Double {
                let x = offsets[i][axis], y = offsets[j][axis]
                let target = max(abs(x), abs(y)) < 4 * Double.leastNormalMagnitude
                    ? (x + y) * 0.5 : 0.5 * x + 0.5 * y
                return abs((potential[j] - potential[i]) * (1 / spacing) - target)
            }
            for i in valid.indices where valid[i] {
                if i % side < side - 1, valid[i + 1] { dx.append(error(i, i + 1, 0)) }
                if i >= side, valid[i - side] { dy.append(error(i, i - side, 1)) }
                errors.add(probe.difference(at: i, vertical: false),
                           probe.difference(at: i, vertical: true), target: offsets[i])
            }
            tested = try probe.compare(validation)
        }
        let edge = fit.map { ErrorSummary(count: $0.edges, rms: $0.rms, p95: $0.p95, maximum: $0.maximum) }
        return try FitDiagnostics(status: graph.edges == 0 ? .noEdges : fit == nil ? .iterationLimit : .converged,
                                  iterations: iterations, residualNorm: residual, topology: graph, fit: fit,
                                  edge: edge, horizontalEdges: ErrorSummary(dx), verticalEdges: ErrorSummary(dy),
                                  points: errors.summary(requested: requested), validation: tested)
    }
}
