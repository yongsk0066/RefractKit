import Foundation
import Testing
@testable import RefractKit

@Suite struct FieldTests {
    @Test func finiteInputs() throws {
        for side in [0, -1, Int.max, 4097] {
            #expect(throws: RefractionError.invalidDimension) {
                _ = try OpticalField(side: side, potential: [], coverage: [])
            }
        }
        #expect(throws: RefractionError.invalidSample("potential", index: 0)) {
            _ = try OpticalField(side: 1, potential: [.nan], coverage: [1])
        }
        #expect(throws: RefractionError.invalidSample("coverage", index: 2)) {
            _ = try OpticalField(side: 2, potential: [0, 1, 1, 1], coverage: [0, 1, -0.2, 1])
        }
        #expect(throws: RefractionError.wrongCount("coverage", expected: 4, actual: 2)) {
            _ = try OpticalField(side: 2, potential: [0, 1, 1, 1], coverage: [0, 1])
        }
        #expect(throws: RefractionError.invalidParameter("spacing")) {
            _ = try OpticalField(side: 1, spacing: .infinity, potential: [0], coverage: [1])
        }
        #expect(throws: RefractionError.invalidImage) {
            _ = try EncodedField.precomputed(side: 1, mapWidth: 1, rgba8: Data([0,0,0,255]),
                                               aperturePNG: Data(), opticalScale: 1)
        }
        #expect(throws: RefractionError.invalidSample("premultiplied gray", index: 0)) {
            _ = try EncodedField.precomputed(side: 1, mapWidth: 1, rgba8: Data([2,2,2,1]),
                                               aperturePNG: Data(), opticalScale: 1)
        }
    }

    @Test func capAndBezel() throws {
        let cap = try Lens.sphericalCap(side: 7, radius: 5, aperture: 3, distance: 2, index: 1.5)
        #expect(abs(cap.potential[24] - 1) < 1e-12)
        #expect(cap.potential[21] == 0)
        #expect(cap.coverage[0] == 0)
        #expect(cap.potential[17] == cap.potential[23])
        #expect(throws: RefractionError.invalidParameter("cap geometry")) {
            _ = try Lens.sphericalCap(side: 5, radius: 2, aperture: 2, distance: 1, index: 1.1)
        }
        let bezel = try Lens.bezel(side: 2, signedDistance: [-2, 0, 1, 2], width: 2,
                                  height: 2, distance: 1, index: 2)
        #expect(bezel.coverage == [0,0,1,1])
        #expect(bezel.potential == [0,0,1,2])
        #expect(throws: RefractionError.invalidParameter("bezel geometry")) {
            _ = try Lens.bezel(side: 1, signedDistance: [0], width: 0, height: 0, distance: 1, index: 2)
        }
    }

    @Test func rangesAndFlatFields() throws {
        let alpha = Array(repeating: 1.0, count: 4)
        let field = try OpticalField(side: 2, spacing: 0.5, potential: [0,1,2,3], coverage: alpha)
        let result = try FieldEncoder.encode(field, gain: 1.2, range: -1...4)
        let encoded = try #require(result.field)
        #expect(encoded.side == 1)
        #expect(encoded.opticalScale == 12)
        #expect(encoded.layout.mapFormat == .rgba8)
        #expect(encoded.layout.maskBytesPerRow == 2)
        #expect(result.maximumError < 0.0002)
        #expect(throws: RefractionError.outsideRange(index: 3)) {
            _ = try FieldEncoder.encode(field, range: 0...2)
        }
        #expect(throws: RefractionError.excessiveGradient(index: 0)) {
            _ = try FieldEncoder.encode(field, maximumGradient: 1.5)
        }
        for variation in [0, Double.ulpOfOne, 8 * Double.ulpOfOne] {
            let flat = try OpticalField(side: 2, potential: [0, 0, 0, variation], coverage: alpha)
            let encoding = try FieldEncoder.encode(flat, range: -1...1)
            #expect(encoding.field == nil)
        }
    }

    @Test func encodingTable() {
        let table = FieldEncoder.lookup
        #expect(table.count == 131072)
        let examples = [(0,0,255), (511,12,189), (512,12,188), (65535,130,132), (65536,163,198)]
        for (i,gray,alpha) in examples {
            #expect(table[i].gray == UInt8(gray))
            #expect(table[i].alpha == UInt8(alpha))
        }
        let error = table.enumerated().map { abs($0.element.height - Double($0.offset) / 131071) }
        #expect(zip(table, table.dropFirst()).allSatisfy { $0.height <= $1.height })
        #expect(table.allSatisfy { $0.gray <= $0.alpha })
        #expect((error.max() ?? 1) < 0.001961)
        #expect((error.prefix(65536).max() ?? 1) < 0.000184)
    }

    @Test func cornerUsesBothComponentsOfTheGradient() throws {
        let f = try OpticalField(side: 2, potential: [0, 1, 1, 1], coverage: [1, 1, 1, 1])
        #expect(throws: RefractionError.excessiveGradient(index: 0)) {
            _ = try FieldEncoder.encode(f, maximumGradient: 1.2)
        }
        #expect(try FieldEncoder.encode(f, maximumGradient: 1.5).field != nil)
    }

    @Test func heightErrorsIdentifyTheInput() {
        #expect(throws: RefractionError.invalidSample("heights", index: 1)) {
            try Lens.heightMap(side: 2, heights: [1, .nan, 0, 1], coverage: [1, 1, 1, 1],
                               distance: 20, index: 1.1)
        }
        #expect(throws: RefractionError.invalidParameter("distance or index")) {
            try Lens.heightMap(side: 2, heights: [0, 1, 0, 1], coverage: [1, 1, 1, 1],
                               distance: .greatestFiniteMagnitude, index: 3)
        }
    }
}
