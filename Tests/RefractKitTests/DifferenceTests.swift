import Testing
@testable import RefractKit

@Suite struct DifferenceTests {
    @Test(arguments: [2, 3, 4, 7, 8])
    func slopesAreMeasuredInPoints(_ n: Int) throws {
        let magnitude = Double.greatestFiniteMagnitude
        let grid = try FieldGrid(side: n, spacing: 4)
        var heights = [Double](), validation = [OffsetSample]()
        for index in 0..<(n * n) {
            let col = index % n, row = index / n
            let center = try grid.center(column: col, row: row)
            heights.append(col == 0 ? -magnitude : col == 1 && n > 2 ? 0 : magnitude)
            let expected = n == 2 ? magnitude / 2 : col <= 1 ? magnitude / 4 : col == 2
                ? (n == 3 ? magnitude / 4 : magnitude / 8) : 0
            validation.append(OffsetSample(point: center, offset: [expected,0]))
        }
        let field = try OpticalField(side: n, spacing: grid.spacing, potential: heights,
                                     coverage: Array(repeating: 1, count: heights.count))
        let report = try field.compareOffsets(validation)
        #expect(report.missingVectors == 0)
        #expect(report.vector?.maximum == 0)
    }

    @Test func overflowingSlopeStillThrows() throws {
        let m = Double.greatestFiniteMagnitude
        let f = try OpticalField(side: 2, potential: [m, m, -m, -m], coverage: [1,1,1,1])
        #expect(throws: RefractionError.invalidParameter("error range")) {
            try f.compareOffsets([.init(point: .zero, offset: .zero)])
        }
    }

    @Test func finiteGainTimesNarrowRange() throws {
        let m = Double.greatestFiniteMagnitude
        let f = try OpticalField(side: 2, potential: [0, 0, 0.125, 0.125], coverage: [1,1,1,1])
        let result = try FieldEncoder.encode(f, gain: m)
        #expect(result.field?.opticalScale == m * 0.25)
        #expect(throws: RefractionError.invalidParameter("range")) {
            try FieldEncoder.encode(f, gain: m, range: 0...1)
        }
    }
}
