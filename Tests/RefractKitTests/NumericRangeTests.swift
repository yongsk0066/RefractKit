import Foundation
import Testing
@testable import RefractKit

@Suite struct NumericRangeTests {
    @Test(arguments: [1e-6, 0.02])
    func reportsLossEvenWhenTheHostStaysClear(_ value: Double) throws {
        let field = try OpticalField(side: 2, potential: [0, 0, 0, value], coverage: [1, 1, 1, 1])
        let report = try FieldEncoder.analyze(field, range: 0...100)
        #expect(report.encoding.field == nil)
        #expect(report.normalizedHeight == nil)
        #expect(abs(report.encoding.maximumError / (value / 200) - 1) < 1e-14)
        #expect(abs(report.encoding.rms / (value / 400) - 1) < 1e-14)
    }

    @Test func rimProductLosesPrecisionBeforeDivision() throws {
        let aperture = 3e-154
        let field = try Lens.sphericalCap(side: 3, spacing: aperture.nextDown, radius: 6e-154,
                                          aperture: aperture, distance: 1e170, index: 2)
        // Rationalized sag from the binary64 inputs in 80-digit decimal.
        for i in [1, 3, 5, 7] {
            #expect(abs(field.potential[i] - 3.8245629142487206) < 1e-13)
        }
    }

    @Test(arguments: [1e-24, 1e-4])
    func pinOnWeakLeafDoesNotEraseAUnitSlope(_ confidence: Double) throws {
        let weights = [1.0, 1, 0, 1, 1, 0, confidence, 0, 0]
        var offsets = Array(repeating: SIMD2<Double>(1, 0), count: 9)
        offsets[6] = SIMD2(0, 2e17)
        let report = try Lens.analyzeFit(side: 3, offsets: offsets,
                                         coverage: weights.map { $0 > 0 ? 1 : 0 }, confidence: weights)
        // The lowest sample must be zero. Its neighbors would need to
        // represent values 1 pt² apart near 1e17, where an ULP is 16.
        #expect(report.status == .iterationLimit)
        #expect(report.fit == nil)
    }

    @Test func treeWithoutACycleChecksTheRestoredEdge() throws {
        let weights = [1.0, 1, 0, 1, 0, 0, 1e-4, 0, 0]
        var offsets = Array(repeating: SIMD2<Double>(1, 0), count: 9)
        offsets[6] = SIMD2(0, 2e17)
        let report = try Lens.analyzeFit(side: 3, offsets: offsets,
                                         coverage: weights.map { $0 > 0 ? 1 : 0 }, confidence: weights)
        #expect(report.status == .iterationLimit)
        #expect(report.fit == nil)
    }

    @Test(arguments: [1e8, 1e17])
    func strongTipAcrossTwoWeakEdges(_ step: Double) throws {
        // The lower square fixes the origin. The tip 0–1 sits two steps
        // above it, so restoration can lose a unit even without re-pinning.
        var weights = Array(repeating: 0.0, count: 16)
        for i in [0, 1, 8, 9, 12, 13] { weights[i] = 1 }
        weights[4] = 1e-4
        var offsets = Array(repeating: SIMD2<Double>(1, 0), count: 16)
        offsets[4] = SIMD2(0, 2 * step)
        let report = try Lens.analyzeFit(side: 4, offsets: offsets,
                                         coverage: weights.map { $0 > 0 ? 1 : 0 }, confidence: weights)
        if step == 1e8 {
            let result = try #require(report.fit)
            #expect(abs(result.field.potential[1] - result.field.potential[0] - 1) < 1e-7)
        } else {
            #expect(report.status == .iterationLimit)
            #expect(report.fit == nil)
        }
    }

    @Test func representablePinOnWeakLeafRetainsItsSlope() throws {
        let weights = [1.0, 1, 0, 1, 1, 0, 1e-4, 0, 0]
        var offsets = Array(repeating: SIMD2<Double>(1, 0), count: 9)
        offsets[6] = SIMD2(0, 2e8)
        let r = try Lens.fit(side: 3, offsets: offsets,
                             coverage: weights.map { $0 > 0 ? 1 : 0 }, confidence: weights)
        #expect(r.field.potential[6] == 0)
        #expect(abs(r.field.potential[1] - r.field.potential[0] - 1) < 1e-7)
    }
}
