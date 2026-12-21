import Testing
@testable import RefractKit

@Suite struct EncoderRangeTests {
    @Test func extremaPreserveTheScalarOrder() {
        let special: [Double] = [
            .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNormalMagnitude,
            -.leastNonzeroMagnitude, .leastNonzeroMagnitude, -0.0, +0.0
        ]
        for count in 1...65 {
            for first in special {
                var values = [Double](repeating: first, count: count)
                for index in values.indices.reversed() {
                    values[index] = special[(index * 13 + count) % special.count]
                    let (lo, hi) = FieldEncoder.extrema(values)
                    #expect(lo.bitPattern == values.min()?.bitPattern)
                    #expect(hi.bitPattern == values.max()?.bitPattern)
                }
            }
        }
        for sign in [-1.0, 1.0] {
            // The first zero in memory belongs to a later SIMD lane.
            let samples = [sign, sign, sign, -0.0, +0.0, sign, sign, sign, -0.0]
            let (lo, hi) = FieldEncoder.extrema(samples)
            #expect(lo.bitPattern == samples.min()?.bitPattern)
            #expect(hi.bitPattern == samples.max()?.bitPattern)
        }
    }

    @Test func sharedRangeReportsFirstViolationInInputOrder() throws {
        for side in [1, 2, 3, 4, 5, 15, 16, 17] {
            let count = side * side
            let coverage = [Double](repeating: 0, count: count)
            for first in [0, count / 2, count - 1] {
                var potential = [Double](repeating: 0, count: count)
                potential[count - 1] = -2
                potential[first] = 1.0.nextUp
                let field = try OpticalField(side: side, potential: potential, coverage: coverage)
                #expect(throws: RefractionError.outsideRange(index: first)) {
                    _ = try FieldEncoder.encode(field, range: -1...1)
                }
            }
        }
    }

    @Test func compressedBookMatchesTheScalarQuantizer() {
        // Build the uncompressed reference without the library's packing
        // or monotone cursor. Search each midpoint independently.
        var raw = [(value: Double, gray: Int, alpha: Int)]()
        raw.append((0, 0, 255))
        for alpha in 1...255 {
            for gray in 1...alpha {
                raw.append((EncodingProfile.decode(gray, alpha), gray, alpha))
            }
        }
        raw.sort { $0.value < $1.value }
        var levels = [(value: Double, gray: Int, alpha: Int)]()
        for entry in raw where entry.value != levels.last?.value { levels.append(entry) }
        let table = FieldEncoder.lookup
        let equal = table.indices.allSatisfy { i in
            let value = Double(i) / Double(table.count - 1)
            var lower = 0
            var upper = levels.count - 1
            while lower + 1 < upper {
                let middle = (lower + upper) / 2
                if levels[middle].value <= value { lower = middle }
                else { upper = middle }
            }
            let high = abs(levels[upper].value - value) <= abs(levels[lower].value - value)
            let expected = levels[high ? upper : lower]
            let entry = table[i]
            return entry.gray == expected.gray && entry.alpha == expected.alpha &&
                entry.height.bitPattern == expected.value.bitPattern
        }
        #expect(equal)
    }
}
