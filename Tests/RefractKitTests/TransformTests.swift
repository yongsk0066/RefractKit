import Foundation
import Testing
@testable import RefractKit

@Suite struct TransformTests {
    private func plane(_ n: Int = 9, spacing: Double = 1) throws -> OpticalField {
        let grid = try FieldGrid(side: n, spacing: spacing)
        let v = (0..<(n*n)).map { i in
            let p = grid.point(i % n, i / n)
            return 10 + 2 * p.x - 3 * p.y
        }
        return try OpticalField(side: n, spacing: spacing, potential: v, coverage: v.map { _ in 0.25 })
    }

    @Test func sampleCentersAndTranslation() throws {
        let grid = try FieldGrid(side: 2, spacing: 0.5)
        #expect(try grid.center(column: 0, row: 0) == SIMD2(-0.25, 0.25))
        #expect(try grid.center(column: 1, row: 1) == SIMD2(0.25, -0.25))
        #expect(throws: RefractionError.self) { try grid.center(column: -1, row: 0) }
        for spacing in [0.1, 0.5, 1.0, 2.0] {
            let input = try plane(8, spacing: spacing)
            let same = try input.pullback(by: .similarity(preserving: .fixedPoints), boundary: .reject)
            #expect(same.potential == input.potential)
            #expect(same.coverage == input.coverage)
        }
        let a = try plane()
        let m = try FieldTransform.similarity(translation: SIMD2(1, 2), preserving: .fixedPoints)
        #expect(throws: RefractionError.self) { try a.pullback(by: m, boundary: .reject) }
        let b = try a.pullback(by: m, boundary: .hide)
        #expect(b.potential[40] == 14)
        #expect(b.coverage[0] == 0)
        #expect(b.coverage[1] == 0.25)
        let c = try a.pullback(by: m, boundary: .constant(-11))
        #expect(c.potential[0] == -11)
        #expect(c.coverage[0] == 0)
        let d = try a.pullback(by: m, boundary: .clamp)
        #expect(d.potential[0] == b.potential[0])
        #expect(d.coverage[0] == 0.25)
    }

    @Test func scaleConventions() throws {
        let field = try plane()
        for rule in [DisplacementScaling.fixedPoints, .relativeToShape] {
            for scale in [0.25, 0.75, 1, 1.5, 3] {
                let m = try FieldTransform.similarity(scale: scale, radians: .pi / 2, preserving: rule)
                let out = try field.pullback(by: m, on: FieldGrid(side: 9, spacing: scale), boundary: .reject)
                let expected = SIMD2(3.0, 2.0) * (rule == .fixedPoints ? 1 : scale)
                let g = try m.gradient(SIMD2(2, -3))
                #expect(abs(g.x - expected.x) < 1e-12 && abs(g.y - expected.y) < 1e-12)
                #expect(abs((out.potential[41] - out.potential[40]) / scale - expected.x) < 1e-11)
                #expect(abs((out.potential[31] - out.potential[40]) / scale - expected.y) < 1e-11)
                #expect(out.coverage == field.coverage)
            }
        }
    }

    @Test func shearReflectionAndInterpolation() throws {
        let input = try plane()
        for (a, b) in [(SIMD2(1.1, 0.2), SIMD2(0.5, 2.0)), (SIMD2(-3.0, 0.0), SIMD2(0, 1))] {
            let shift = SIMD2(0.25, -0.33)
            let m = try FieldTransform(xAxis: a, yAxis: b, translation: shift, gain: -2, bias: 7)
            let out = try input.pullback(by: m, on: FieldGrid(side: 7, spacing: 0.25), boundary: .reject)
            let g = try m.gradient(SIMD2(2, -3))
            for i in 0..<49 {
                let p = out.grid.point(i % 7, i / 7) - shift
                let expected = -13 + p.x * g.x + p.y * g.y
                #expect(abs(expected - out.potential[i]) < 1e-12)
            }
        }
    }

    @Test func invalidInputsAndConditioning() throws {
        for a in [0, 1e-12, .infinity, .nan] {
            #expect(throws: RefractionError.self) {
                try FieldTransform(xAxis: SIMD2(1, 0), yAxis: SIMD2(1, a))
            }
        }
        for x in [1e-220, 1e210] {
            let m = try FieldTransform(xAxis: SIMD2(x, 0), yAxis: SIMD2(0, x))
            #expect(m.conditionNumber == 1)
            #expect(abs(try m.sourcePoint(for: SIMD2(x, 0)).x - 1) < 1e-12)
        }
        let singleton = try plane(1)
        #expect(throws: RefractionError.self) {
            try singleton.pullback(by: .similarity(preserving: .fixedPoints), boundary: .constant(.nan))
        }
        #expect(throws: RefractionError.self) { try singleton.addingPotential(of: plane()) }
        #expect(throws: RefractionError.self) { try singleton.addingPotential(of: singleton, weight: .infinity) }
        #expect(throws: RefractionError.self) { try singleton.addingPotential(of: singleton, coverage: [-1]) }
    }

    @Test func independentMaskAndComposition() throws {
        let a = try plane(3)
        let b = try OpticalField(side: 3, potential: a.potential, coverage: Array(repeating: 0, count: 9))
        let c = try a.addingPotential(of: b, weight: -1)
        #expect(c.potential.allSatisfy { $0 == 0 })
        #expect(c.coverage == a.coverage)
        let d = try a.addingPotential(of: b, weight: 2, coverage: b.coverage)
        #expect(d.coverage == b.coverage)
        #expect(d.potential[4] == 30)
    }

    @Test func roundedAperture() throws {
        let grid = try FieldGrid(side: 41)
        let d = try Lens.roundedRectangle(on: grid, size: SIMD2(36, 12), cornerRadius: 6)
        #expect(d[20 * 41 + 20] == 6)
        #expect(d[20 * 41 + 38] == 0)
        #expect(d[20 * 41 + 39] == -1)
        #expect(d[14 * 41 + 38] < 0)
        let f = try Lens.bezel(side: grid.side, signedDistance: d, width: 4, height: 3, distance: 10, index: 1.1)
        #expect(f.coverage[20 * 41 + 38] == 0)
        #expect(abs(f.potential[20 * 41 + 36] - 1.5) < 1e-12)
        #expect(throws: RefractionError.self) {
            try Lens.roundedRectangle(on: grid, size: SIMD2(40, 5), cornerRadius: 3)
        }
    }
}

extension TransformTests {
    @Test func exactGridNodesSurviveDecimalSpacingAndQuarterTurns() throws {
        let rotation = try FieldTransform.similarity(radians: .pi / 2, preserving: .fixedPoints)
        for side in [4, 7, 13] {
            let grid = try FieldGrid(side: side, spacing: 0.1)
            let values = (0..<(side * side)).map(Double.init)
            let mask = values.indices.map { ($0 % side + $0 / side).isMultiple(of: 2) ? 1.0 : 0.0 }
            let sparse = try OpticalField(side: side, spacing: grid.spacing, potential: values, coverage: mask)
            let rotated = try sparse.pullback(by: rotation, boundary: .reject)
            let indices = values.indices.map { ($0 % side) * side + side - 1 - $0 / side }
            #expect(rotated.coverage == indices.map { mask[$0] })
            #expect(rotated.potential == indices.map { values[$0] })
            let full = try plane(side, spacing: grid.spacing)
            let tests = values.indices.map {
                OffsetSample(point: grid.point($0 % side, $0 / side), offset: SIMD2(2, -3))
            }
            let result = try full.compareOffsets(tests)
            #expect(result.missingVectors == 0)
            #expect((result.vector?.maximum ?? .infinity) < 1e-12)
            let outside = OffsetSample(point: grid.point(0, 0) - SIMD2(1e-10, 0), offset: .zero)
            #expect(try full.compareOffsets([outside]).missingVectors == 1)
        }
    }
}
