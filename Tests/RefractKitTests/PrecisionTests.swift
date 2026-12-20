import Foundation
import Testing
@testable import RefractKit

@Suite struct PrecisionTests {
    @Test(arguments: [17, 60, 92, 200])
    func aWeakLeafCannotSetTheErrorBudgetForTheStrongSquare(_ exponent: Int) throws {
        let target = pow(10.0, Double(exponent))
        let weight = exponent == 17 ? 1e-24 : (exponent == 200 ? 1e-250 : pow(10.0, -Double(exponent) - 20))
        let confidence = [0.0, weight, 0, 1, 1, 0, 1, 1, 0]
        let coverage = confidence.map { $0 > 0 ? 1.0 : 0 }
        var offsets = Array(repeating: SIMD2<Double>(1, 0), count: 9)
        offsets[1] = SIMD2(0, 2 * target)
        let fit = try Lens.fit(side: 3, offsets: offsets, coverage: coverage, confidence: confidence)
        for i in [3, 6] {
            #expect(abs(fit.field.potential[i]) < 1e-8)
            #expect(abs(fit.field.potential[i + 1] - 1) < 1e-8)
        }
        #expect(abs(fit.field.potential[1] / target - 1) < 1e-9)
        // Removing the free leaf makes one iteration sufficient on
        // this square. Verify the recovered grid as well as convergence.
        let early = try Lens.fit(side: 3, offsets: offsets, coverage: coverage,
                                 confidence: confidence, iterationLimit: 1)
        #expect(early.iterations <= 1)
        #expect(early.field.potential == fit.field.potential)
        #expect(early.rms < 1e-10)
    }

    @Test func fixedPointGradientKeepsItsMagnitudeAcrossExponents() throws {
        for (scale, value) in [(1e-220, 1e100), (1e210, 1e-120)] {
            let t = try FieldTransform.similarity(scale: scale, preserving: .fixedPoints)
            let g = try t.gradient(SIMD2(value, -value))
            #expect(abs(g.x / value - 1) < 1e-14)
            #expect(abs(g.y / value + 1) < 1e-14)
        }
        let flat = try FieldTransform(xAxis: [1e-220, 0], yAxis: [0, 1e-220], gain: 0)
        #expect(try flat.gradient([1e100, 0]) == .zero)
        #expect(throws: RefractionError.self) { try flat.gradient([.infinity, 0]) }
    }

    @Test func conditionOfNearParallelAxes() throws {
        // Spectral condition from the exact binary64 inputs evaluated
        // independently with 80 decimal digits of precision.
        let a = try FieldTransform(xAxis: [1.0000001, 1.0000002], yAxis: [1.0000003, 1.000000441])
        #expect(abs(a.conditionNumber - 97_561_063.5497601) < 1e-6)
        #expect(throws: RefractionError.self) {
            try FieldTransform(xAxis: [1.0000001, 1.0000002], yAxis: [1.0000003, 1.00000044])
        }
    }

    @Test func capPreservesHeightAcrossReciprocalLengthScales() throws {
        let field = try Lens.sphericalCap(side: 3, spacing: 1e-172, radius: 1e-170,
                                          aperture: 0.5e-170, distance: 1e170, index: 2)
        #expect(abs(field.potential[4] - (1 - sqrt(0.75))) < 1e-14)
    }

    @Test func wholeExtentsAreStableAndInvisibleMasksClose() throws {
        func field(_ spacing: Double, _ alpha: Double) throws -> OpticalField {
            try OpticalField(side: 49, spacing: spacing, potential: (0..<2401).map(Double.init),
                             coverage: Array(repeating: alpha, count: 2401))
        }
        #expect(try FieldEncoder.encode(field(1.0 / 49, 1)).field?.side == 1)
        #expect(throws: RefractionError.self) { try FieldEncoder.encode(field(1.0 / 49 + 1e-9, 1)) }
        #expect(try FieldEncoder.encode(field(1, 0.49 / 255)).field == nil)
        #expect(try FieldEncoder.encode(field(1, 0.5 / 255)).field != nil)
    }

    @Test func gradientLimitAppliesAtBothSidesOfAnInteriorCorner() throws {
        let values = [0.0, 0, 0, 0, 1, 1, 0, 1, 1]
        for samples in [values, Array(values.reversed())] {
            let f = try OpticalField(side: 3, potential: samples, coverage: Array(repeating: 1, count: 9))
            #expect(throws: RefractionError.self) { try FieldEncoder.encode(f, maximumGradient: 1.2) }
            #expect(try FieldEncoder.encode(f, gain: 5, maximumGradient: 1.5).field != nil)
        }
    }

    @Test(arguments: [1e17, 1e20])
    func aBranchKeepsItsUnloadedNeighbors(_ displacement: Double) throws {
        let confidence = [0.0, 1e-4, 0, 1, 1, 1, 0, 0, 1]
        let coverage = confidence.map { $0 > 0 ? 1.0 : 0 }
        var offsets = Array(repeating: SIMD2<Double>.zero, count: 9)
        offsets[1] = SIMD2(0, 2 * displacement)
        offsets[5] = SIMD2(2, 0)
        let fit = try Lens.fit(side: 3, offsets: offsets, coverage: coverage, confidence: confidence)
        #expect(abs(fit.field.potential[5]) < 1e-9)
        for i in [3, 4] { #expect(abs(fit.field.potential[i] + 1) < 1e-9) }
    }

    @Test func smallOffAxisTermsSurviveCancellationOfScale() throws {
        let t = try FieldTransform(xAxis: [0.5, 0.5e-25], yAxis: [-0.5e-25, 0.5], gain: 1e-300)
        let g = try t.gradient([0, 1e300])
        #expect(abs(g.x / -2e-25 - 1) < 1e-14)
        #expect(abs(g.y - 2) < 1e-14)
    }

    @Test func largeSpheresAndShallowApertures() throws {
        let shallow = try Lens.sphericalCap(side: 3, spacing: 1e-172, radius: 1, aperture: 1e-170,
                                            distance: 1e300, index: 2)
        #expect(abs(shallow.potential[4] / 5e-41 - 1) < 1e-14)
        let large = try Lens.sphericalCap(side: 3, spacing: 1e168, radius: 1e170,
                                          aperture: 0.5e170, distance: 1e-170, index: 2)
        #expect(abs(large.potential[4] - (1 - sqrt(0.75))) < 1e-14)
    }

    @Test func aCommonRangeCanCollapseTheEntireMap() throws {
        let f = try OpticalField(side: 2, potential: [0, 0, 0, 1e-6], coverage: [1, 1, 1, 1])
        #expect(try FieldEncoder.encode(f, range: 0...100).field == nil)
    }

    @Test func equalHeightCodesAtDistinctIndices() throws {
        let f = try OpticalField(side: 2, potential: [0, 0, 0, 0.02], coverage: [1, 1, 1, 1])
        #expect(try FieldEncoder.encode(f, range: 0...100).field == nil)
    }

    @Test func tiltBelowTheInverseMatrixPrecision() throws {
        let move = try FieldTransform(xAxis: [5e299, 5e274], yAxis: [-5e274, 5e299], gain: 1e300)
        let g = try move.gradient([0, 1])
        #expect(abs(g.x / -2e-25 - 1) < 1e-14)
        #expect(abs(g.y - 2) < 1e-14)
        let p = try move.sourcePoint(for: [0, 5e299])
        #expect(abs(p.x / 1e-25 - 1) < 1e-14)
        #expect(throws: RefractionError.self) {
            try FieldTransform.similarity(scale: 1e-250, radians: 1e-100, preserving: .fixedPoints)
        }
    }

    @Test func sagCanUnderflowBeforeTheFinalProduct() throws {
        let cap = try Lens.sphericalCap(side: 3, spacing: 1e-152, radius: 1e150,
                                       aperture: 1e-150, distance: 1e300, index: 2)
        #expect(abs(cap.potential[4] / 5e-151 - 1) < 1e-14)
    }

    @Test(arguments: [1e12, 1e17, 1e20])
    func aWeakChainPreservesTheStrongEdge(_ amount: Double) throws {
        var w = [Double](repeating: 0, count: 16)
        for i in [0, 4] { w[i] = 1e-4 }
        for i in [8, 9, 10, 14] { w[i] = 1 }
        var offsets = Array(repeating: SIMD2<Double>.zero, count: 16)
        offsets[4].y = 2 * amount
        offsets[10].x = 2
        let fit = try Lens.fit(side: 4, offsets: offsets,
                               coverage: w.map { $0 > 0 ? 1 : 0 }, confidence: w)
        for i in [8, 9] { #expect(abs(fit.field.potential[i] + 1) < 1e-9) }
        #expect(abs(fit.field.potential[10]) < 1e-9)
        #expect(abs(fit.field.potential[0] / amount - 2) < 1e-9)
    }

    @Test(arguments: [1e12, 1e17, 1e20])
    func aWeakCycleHasAnIndependentStrongBridge(_ amount: Double) throws {
        let w = [1e-4, 1e-4, 0, 1, 1, 1, 0, 0, 1]
        var d = Array(repeating: SIMD2<Double>.zero, count: 9)
        d[1].y = 2 * amount
        d[5].x = 2
        let fit = try Lens.fit(side: 3, offsets: d, coverage: w.map { $0 > 0 ? 1 : 0 }, confidence: w)
        // Connecting the top-left point adds a cycle. Its two lower
        // values may differ, but the bridge out of the cycle is exact.
        #expect(abs(fit.field.potential[4] + 1) < 1e-9)
        #expect(abs(fit.field.potential[5]) < 1e-9)
        #expect(abs((fit.field.potential[4] - fit.field.potential[3]) / amount + 1 / 30001.0) < 1e-12)
    }
}
