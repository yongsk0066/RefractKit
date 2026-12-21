import Foundation
import Testing
@testable import RefractKit

@Suite struct FitUnitTests {
    @Test(arguments: [2, 8])
    func aRepresentableSlopeCanHaveAnUnderflowedLoad(_ side: Int) throws {
        let count = side * side
        let dx: Double = 0x1p-720
        let pitch: Double = 0x1p460
        for weighted in [false, true] {
            let measured = [SIMD2<Double>](repeating: SIMD2(dx, -2 * dx), count: count)
            let weights: [Double]? = weighted ? (0..<count).map { $0.isMultiple(of: 2) ? 1 : 0.25 } : nil
            let result = try Lens.fit(side: side, spacing: pitch, offsets: measured,
                                      coverage: [Double](repeating: 1, count: count), confidence: weights)
            let error = result.field.potential.enumerated().map { i, v in
                abs(v / (pitch * dx) - Double(i % side + 2 * (i / side - side + 1)))
            }
            #expect(error.max()! < 1e-8)
            #expect(result.maximum / dx < 1e-8)
        }
    }

    @Test func equalSubnormalSlopeSamplesCannotAverageToZero() throws {
        let d = Double.leastNonzeroMagnitude
        let z = try Lens.fit(side: 2, spacing: 0x1p256, offsets: Array(repeating: SIMD2(d, 0), count: 4),
                             coverage: [1, 1, 1, 1])
        #expect(z.field.potential[1] == 0x1p-818)
        #expect(z.field.potential[3] == 0x1p-818)
    }

    @Test func aZeroBudgetStillUsesTheSuppliedUnits() throws {
        let step: Double = 0x1p410
        let dx: Double = 0x1p-600
        let offsets = Array(repeating: SIMD2(dx, 0), count: 4)
        do {
            _ = try Lens.fit(side: 2, spacing: step, offsets: offsets,
                             coverage: [1, 1, 1, 1], iterationLimit: 0)
            Issue.record("The linear system has a nonzero right-hand side.")
        } catch RefractionError.didNotConverge(let steps, let residual) {
            #expect(steps == 0)
            #expect(abs(residual / (dx / step) - sqrt(3.0)) < 1e-12)
        }
    }

    @Test func thePhysicalWeightRangeStillApplies() throws {
        #expect(throws: RefractionError.invalidParameter("weight range")) {
            _ = try Lens.fit(side: 2, spacing: 0x1p460, offsets: Array(repeating: SIMD2(1, 0), count: 4),
                             coverage: [1, 1, 1, 1], confidence: [1, 1, 1, 0x1p-208])
        }
    }
}
