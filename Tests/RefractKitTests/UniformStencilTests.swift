import Testing
@testable import RefractKit

@Suite struct UniformStencilTests {
    // Increasing confidence at a single site selects the graph representation
    // without changing any edge weight. The weaker endpoint still wins.
    @Test(arguments: [8, 9, 13, 16, 23, 32])
    func preservesTheGraphSolution(side: Int) throws {
        let n = side * side
        let offsets = (0..<n).map { i in
            SIMD2(Double((i * 13) % 71) / 47 - 0.5, Double((i * 3) % 57) / 79 - 0.25)
        }
        for cut in 0...3 {
            var coverage = [Double](repeating: 1, count: n)
            var flat = [Double](repeating: 1, count: n)
            for i in 1..<n {
                if cut == 1, (i % side == side / 2 || i % 13 == 0) { coverage[i] = 0 }
                if cut == 2, (i % side + i / side).isMultiple(of: 2) { flat[i] = 0 }
                if cut == 3 {
                    coverage[i] = i % 11 == 0 ? 0 : 0.25
                    if i % 5 == 0 { flat[i] = 0 }
                }
            }
            var different = flat
            different[0] = 2
            func solve(_ weights: [Double]) throws -> DisplacementFit {
                try Lens.fit(side: side, spacing: 1 / 3, offsets: offsets, coverage: coverage, confidence: weights)
            }
            func bits(_ fit: DisplacementFit) -> [UInt64] {
                let values = [fit.maximum, fit.rms, fit.p95, fit.coveredArea, fit.residualNorm]
                return (values + fit.field.potential).map(\.bitPattern)
            }
            let a = try solve(flat)
            let b = try solve(different)
            let same = bits(a) == bits(b)
            #expect(same)
            #expect(a.edges == b.edges)
            #expect(a.iterations == b.iterations)
            #expect(a.components == b.components)
            #expect(a.isolatedSamples == b.isolatedSamples)
        }
    }

    @Test func confidenceDoesNotBridgeAnEmptyColumn() throws {
        let n = 11
        let coverage = (0..<(n * n)).map { $0 % n == 4 ? 0.0 : 1.0 }
        let offsets = Array(repeating: SIMD2(0.75, -0.125), count: coverage.count)
        for weight in [Double.leastNormalMagnitude, 1.0, Double.greatestFiniteMagnitude] {
            let fit = try Lens.fit(side: n, offsets: offsets, coverage: coverage,
                                   confidence: Array(repeating: weight, count: coverage.count))
            #expect(fit.components == 2)
            #expect(fit.field.potential[n * (n - 1)] == 0)
            #expect(fit.field.potential[n * (n - 1) + 5] == 0)
            #expect(fit.maximum < 1e-8)
        }
    }
}
