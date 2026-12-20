import Testing
@testable import RefractKit

@Suite struct FitTests {
    let opaque = [Double](repeating: 1, count: 25)

    @Test func constantAndQuadratic() throws {
        let constant = [SIMD2<Double>](repeating: [2,-1], count: 25)
        let plane = try Lens.fit(side: 5, offsets: constant, coverage: opaque)
        #expect(plane.components == 1 && plane.edges == 40)
        #expect(plane.field.potential[20] == 0)
        #expect(abs(plane.field.potential[4] - 4) < 1e-8)
        #expect(plane.rms < 1e-8)
        let grid: [SIMD2<Double>] = (0..<25).map { i in
            let x = Double(i % 5) * 0.5
            let y = Double(4 - i / 5) * 0.5
            return SIMD2<Double>(x, y)
        }
        let parabola = try Lens.fit(side: 5, spacing: 0.5, offsets: grid, coverage: opaque)
        for (i,p) in grid.enumerated() {
            let expected: Double = (p.x * p.x + p.y * p.y) / 2
            let actual = parabola.field.potential[i]
            #expect(abs(actual - expected) < 1e-7)
        }
        #expect(parabola.coveredArea == 6.25)
        #expect(throws: RefractionError.self) {
            _ = try Lens.fit(side: 5, offsets: constant, coverage: opaque, iterationLimit: 1)
        }
    }

    @Test func holesAndDisconnectedRegions() throws {
        let gradient = [SIMD2<Double>](repeating: [2,-1], count: 25)
        var coverage = opaque
        for i in [2,7,12,17,22,18,23,19] { coverage[i] = 0 }
        let fit = try Lens.fit(side: 5, offsets: gradient, coverage: coverage)
        #expect(fit.components == 2)
        #expect(fit.isolatedSamples == 1)
        #expect(fit.rms < 1e-8)
        #expect(fit.field.potential[24] == 0)
        #expect(fit.field.potential[20] == 0)
        #expect(fit.field.potential[13] == 0)
        let separated = try Lens.fit(side: 5, offsets: gradient, coverage: opaque, confidence: coverage)
        #expect(separated.components == 2)
        #expect(separated.isolatedSamples == 9)
        #expect(throws: RefractionError.emptyDomain) {
            _ = try Lens.fit(side: 1, offsets: [.zero], coverage: [0])
        }
    }

    @Test func vortexCannotBeRepresentedExactly() throws {
        let field = (0..<25).map { SIMD2(Double($0 / 5) - 2, Double($0 % 5) - 2) }
        let fit = try Lens.fit(side: 5, offsets: field, coverage: opaque)
        #expect(fit.rms > 0.5)
        #expect(fit.maximum >= fit.p95)
        #expect(fit.residualNorm < 1e-6)
    }
}
