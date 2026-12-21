import Foundation
import Testing
@testable import RefractKit

@Suite struct CellIntegralTests {
    @Test func cellStraddlingAnEdge() {
        let f = CellIntegral(size: [4, 6], cornerRadius: 0)
        #expect(f.measure(at: [2, 0], spacing: 1).value == 0.5)
        #expect(f.measure(at: [2, 3], spacing: 1).value == 0.25)
        #expect(f.measure(at: [-2.25, 0], spacing: 1).value == 0.25)
    }

    @Test func apertureSmallerThanOneCell() {
        let f = CellIntegral(size: [0.5, 0.5], cornerRadius: 0.25)
        let estimate = f.measure(at: .zero, spacing: 1)
        #expect(estimate.low <= Double.pi / 16)
        #expect(estimate.high >= Double.pi / 16)
        #expect((estimate.value * 255).rounded() == 50)
    }

    @Test(arguments: [0.0, 0.5, 3.5, 7.0])
    func maskAndIntegratedArea(_ radius: Double) throws {
        let size = SIMD2<Double>(17.5,14)
        let f = CellIntegral(size: size, cornerRadius: radius)
        let grid = try FieldGrid(side: 48, spacing: 0.5)
        let expected = size.x * size.y - (4 - .pi) * radius * radius
        let count = grid.side * grid.side
        for delta in [SIMD2<Double>(0.2,-0.17), SIMD2(-0.9, 0.58)] {
            let intervals = (0..<count).map { i in
                f.measure(at: grid.point(i % grid.side, i / grid.side) - delta, spacing: grid.spacing)
            }
            let lower = intervals.reduce(0.0) { $0 + $1.low } * 0.25
            let upper = intervals.reduce(0.0) { $0 + $1.high } * 0.25
            #expect(lower - 1e-9 <= expected && expected <= upper + 1e-9)
            let source = try OpticalField(side: grid.side, spacing: grid.spacing,
                potential: (0..<count).map { Double($0 % grid.side) },
                coverage: intervals.map { min(1, max(0, $0.value)) })
            let encoded = try #require(FieldEncoder.encode(source).field)
            let bytes = try #require(encoded.aperture.dataProvider?.data) as Data
            let pitch = encoded.layout.maskBytesPerRow
            let consistent = intervals.indices.allSatisfy { i in
                let code = Double(bytes[i / grid.side * pitch + i % grid.side])
                let v = intervals[i]
                return code >= v.low * 255 - 0.50001 && code <= v.high * 255 + 0.50001
            }
            #expect(consistent)
        }
    }
}
