import Testing
@testable import RefractKit

@Suite struct AffinePrecisionTests {
    @Test func subtractionsThatOverflowBeforeApplyingTheInverse() throws {
        let a = Double.greatestFiniteMagnitude
        let t = try FieldTransform(xAxis: [a, 0], yAxis: [0, a], translation: [-a, a])
        #expect(try t.sourcePoint(for: [a, -a]) == [2, -2])
        #expect(throws: RefractionError.invalidParameter("inverse position")) {
            try t.sourcePoint(for: [.infinity, 0])
        }
        let u = try FieldTransform(xAxis: [0.5, 0], yAxis: [0, 0.5])
        #expect(throws: RefractionError.invalidParameter("inverse position")) {
            try u.sourcePoint(for: [a, 0])
        }
    }

    @Test(arguments: [0x1p-650, 1.0, 0x1p650])
    func shearRetainsSmallDifferences(_ scale: Double) throws {
        let h = 0x1p-29
        let t = try FieldTransform(xAxis: [1, 0], yAxis: [1 + h, 1])
        let g = try t.gradient([scale * (1 - h), scale])
        let p = try t.sourcePoint(for: [scale, scale * (1 - h)])
        #expect(g.y == scale * h * h)
        #expect(p.x == scale * h * h)
        let shift = try FieldTransform(xAxis: [1, 0], yAxis: [1, 1], translation: [scale, 0])
        let high = scale * 0x1p70
        #expect(try shift.sourcePoint(for: [high, high]).x == -scale)
    }

    @Test func shearSmallerThanANormalizedColumnSurvivesTheFinalGain() throws {
        let a = 0x1p1000, b = 0x1p-400
        let t = try FieldTransform(xAxis: [a, 0], yAxis: [b, a], gain: a)
        #expect(try t.gradient([a, 0]) == [a, -b])
        #expect(try t.gradient([0, a]) == [0, a])
    }

    @Test func compositionRoundsOnceAndStillRejectsOverflow() throws {
        func field(_ v: Double) throws -> OpticalField {
            try OpticalField(side: 1, potential: [v], coverage: [1])
        }
        let max = Double.greatestFiniteMagnitude
        let h = 0x1p-29
        for (x, y, scale, result) in [(-max, max, 2.0, max), (-1.0, 1 - h, 1 + h, -h * h)] {
            let den = try field(x), num = try field(y)
            let action = try FieldTransform(xAxis: [1, 0], yAxis: [0, 1], gain: scale, bias: x)
            #expect(try den.addingPotential(of: num, weight: scale).potential == [result])
            #expect(try num.pullback(by: action, boundary: .reject).potential == [result])
            let displaced = try FieldTransform(xAxis: [1, 0], yAxis: [0, 1], translation: [2, 0],
                                               gain: scale, bias: x)
            let exterior = try num.pullback(by: displaced, boundary: .constant(y))
            #expect(exterior.potential == [result])
            #expect(exterior.coverage == [0])
        }
        let bright = try field(max)
        #expect(throws: RefractionError.invalidSample("potential", index: 0)) {
            try bright.addingPotential(of: bright)
        }
    }

    @Test(arguments: [0x1p-90, 0x1p-200, 0x1p-901])
    func translationSurvivesCancellationOfRoundedProducts(_ tiny: Double) throws {
        let a = 1.0 + 0x1p-29
        let b = 1.0 - 0x1p-29
        let c = a * b
        let residual = c.addingProduct(-a, b)
        let t = try FieldTransform(xAxis: [1, 0], yAxis: [a, 1], translation: [residual, tiny])
        #expect(try t.sourcePoint(for: [c, b]).x == a * tiny)
    }
}
