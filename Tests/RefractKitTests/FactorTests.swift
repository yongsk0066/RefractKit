import Foundation
import Testing
@testable import RefractKit

@Suite struct FactorTests {
    @Test func theFinalScaleCanRecoverAnUnderflowedFactor() throws {
        let d = Double.leastNonzeroMagnitude
        let h: Double = 0x1p1023
        for (index, sign) in [(1.5, 1.0), (0.5, -1.0)] {
            let map = try Lens.heightMap(side: 2, heights: [h, -h, 0, 1],
                                         coverage: [1, 1, 1, 1], distance: d, index: index)
            #expect(map.potential == [sign * 0x1p-52, -sign * 0x1p-52, 0, 0])
            let cap = try Lens.sphericalCap(side: 1, radius: 5 * 0x1p1000, aperture: 3 * 0x1p1000,
                                            distance: d, index: index)
            let expected = sign * 0x1p-75
            #expect(abs(cap.potential[0] - expected) <= 3 * expected.ulp)
            let ring = try Lens.bezel(side: 1, signedDistance: [0.5], width: 1, height: -h,
                                      distance: d, index: index)
            #expect(ring.potential[0] == -sign * 0x1p-53)
        }
    }

    @Test func aSubnormalRoundedUpBeforeMultiplicationLosesPrecision() throws {
        let map = try Lens.heightMap(side: 1, heights: [0x1p1023], coverage: [1],
                                     distance: 3 * .leastNonzeroMagnitude, index: 1.5)
        #expect(map.potential[0] == 3 * 0x1p-52)
    }

    @Test func bezelMultipliesTheThreePowersBeforeRounding() throws {
        let t: Double = 0x1p-44
        let ring = try Lens.bezel(side: 2, signedDistance: [1, 0, t, -t], width: 1, height: 0x1p-1000,
                                  distance: 0x1p1023, index: 2)
        let value = 0x1p-109 * (10 + t * (6 * t - 15))
        #expect(ring.coverage == [1, 0, 1, 0])
        #expect(ring.potential == [0x1p23, 0, value, 0])
    }

    @Test func ordinaryHeightsKeepTheirOrderOfOperations() throws {
        let levels: [Double] = [-5.1, 0, 1.2e-6, 9.08]
        let factor = 371.3 * (1.1 - 1)
        let map = try Lens.heightMap(side: 2, heights: levels, coverage: [1, 1, 1, 1],
                                     distance: 371.3, index: 1.1)
        #expect(map.potential.map(\.bitPattern) == levels.map { (factor * $0).bitPattern })
        let ring = try Lens.bezel(side: 2, signedDistance: [0, 0.25, 0.5, 1.0], width: 1,
                                  height: 0x1p-1040, distance: 0, index: 1.5)
        #expect(ring.potential == [0, 0, 0, 0])
        #expect(throws: RefractionError.invalidParameter("distance or index")) {
            _ = try Lens.heightMap(side: 1, heights: [0], coverage: [1],
                                   distance: .greatestFiniteMagnitude, index: 3)
        }
    }
}
