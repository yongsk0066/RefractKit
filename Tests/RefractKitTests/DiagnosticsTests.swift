import Foundation
import Testing
@testable import RefractKit

@Suite struct DiagnosticsTests {
    let covered = Array(repeating: 1.0, count: 9)
    let wind = Array(repeating: SIMD2(2.0, -3.0), count: 9)

    @Test func zeroCoverageConfidenceAndIsolatedVertices() throws {
        for (coverage, confidence) in [([Double](repeating: 0, count: 9), covered),
                                       (covered, [Double](repeating: 0, count: 9))] {
            let r = try Lens.analyzeFit(side: 3, offsets: wind, coverage: coverage, confidence: confidence)
            #expect(r.status == .noEdges)
            #expect(r.fit == nil && r.edge == nil)
            #expect(r.residualNorm == nil && r.points.vector == nil)
            #expect(r.topology.vertices == 0 && r.topology.components == 0)
            #expect(r.points.missingVectors == coverage.filter { $0 > 0 }.count)
        }
        let checker = covered.indices.map { $0.isMultiple(of: 2) ? 1.0 : 0.0 }
        let r = try Lens.analyzeFit(side: 3, offsets: wind, coverage: checker)
        #expect(r.topology.components == 5 && r.topology.isolated == 5)
        #expect(r.points.horizontal == nil && r.points.vertical == nil)
        #expect(r.topology.holeCirculation == nil)
    }

    @Test func alternatingEndpointsCanDisappearInEdgeAverages() throws {
        let stripes = (0..<16).map { SIMD2($0.isMultiple(of: 2) ? 1.0 : -1.0, 0) }
        let r = try Lens.analyzeFit(side: 4, offsets: stripes, coverage: Array(repeating: 1, count: 16))
        #expect(r.edge?.rms == 0 && r.points.vector?.rms == 1)
        #expect(r.points.vector?.p95 == 1 && r.points.horizontal?.maximum == 1)
        #expect(r.points.vertical?.maximum == 0)
        #expect(r.topology.cells == 9 && r.topology.holes == 0)
        #expect(r.topology.cellCirculation?.integral.rms == 0)
    }

    @Test func circulationAtCellsAndAnIndependentHole() throws {
        let grid = try FieldGrid(side: 3)
        let spin = covered.indices.map { i in
            let p = grid.point(i % 3, i / 3)
            return SIMD2(-p.y, p.x) * 0.5
        }
        let full = try Lens.analyzeFit(side: 3, offsets: spin, coverage: covered)
        #expect(full.topology.cellCirculation?.integral.maximum == 1)
        #expect(full.topology.cells == 4 && full.topology.holes == 0)
        #expect(try #require(full.edge).rms > 0)
        var hole = covered
        hole[4] = 0
        let sparse = try Lens.analyzeFit(side: 3, offsets: spin, coverage: hole)
        #expect(sparse.topology.holes == 1 && sparse.topology.cells == 0)
        #expect(sparse.topology.cellCirculation == nil)
        #expect(sparse.topology.holeCirculation?.integral.maximum == 4)
        #expect(sparse.topology.holeCirculation?.perUnitLength.maximum == 0.5)
        #expect(sparse.points.vector?.count == 4 && sparse.points.missingVectors == 4)
    }

    @Test func allThreeByThreeMasks() throws {
        // An independent flood fill checks Euler's relation for every small grid.
        let grid = try FieldGrid(side: 3)
        for pattern in 0..<512 {
            let v = (0..<9).map { (pattern & (1 << $0)) > 0 }
            var unseen = Set(v.indices.filter { v[$0] })
            var components = 0
            while let first = unseen.popFirst() {
                components += 1
                var stack = [first]
                while let i = stack.popLast() {
                    for j in v.indices where abs(i % 3 - j % 3) + abs(i / 3 - j / 3) == 1 {
                        if unseen.remove(j) != nil { stack.append(j) }
                    }
                }
            }
            let cells = [0, 1, 3, 4].filter { i in v[i] && v[i+1] && v[i+3] && v[i+4] }.count
            let t = try FaceWalk(grid: grid, offsets: wind, valid: v).analyze()
            #expect(t.components == components && t.cells == cells)
            #expect(t.holes == (pattern == 495 ? 1 : 0))
        }
    }

    @Test func partialAxesIndependentValidationAndZeroConfidence() throws {
        let lines = [1.0, 1, 1, 0, 0, 0, 1, 1, 1]
        let r = try Lens.analyzeFit(side: 3, offsets: wind, coverage: covered, confidence: lines)
        #expect(r.topology.components == 2 && r.topology.edges == 4)
        #expect(r.points.horizontal?.count == 6)
        #expect(r.points.vertical == nil && r.points.vector == nil)
        #expect(r.points.missingVectors == 9)
        let samples = [OffsetSample(point: SIMD2(0.5, -0.75), offset: SIMD2(2, -3)),
                       OffsetSample(point: SIMD2(-0.25, 0.5), offset: SIMD2(2, -2)),
                       OffsetSample(point: SIMD2(10, 0), offset: .zero)]
        let a = try Lens.analyzeFit(side: 3, offsets: wind, coverage: covered, validation: samples)
        #expect(a.validation.missingVectors == 1)
        #expect(abs(try #require(a.validation.vector).rms - sqrt(0.5)) < 1e-10)
        let f = try Lens.fit(side: 3, offsets: wind, coverage: covered)
        #expect(f.field.potential == a.fit?.field.potential)
        #expect(f.iterations == a.iterations)
    }

    @Test func nonconvergenceAndInvalidData() throws {
        let r = try Lens.analyzeFit(side: 3, offsets: wind, coverage: covered, iterationLimit: 0)
        #expect(r.status == .iterationLimit && r.iterations == 0)
        #expect(r.topology.edges == 12 && r.fit == nil && r.edge == nil)
        #expect(try #require(r.residualNorm) > 0)
        #expect(try Lens.analyzeFit(side: 3, offsets: wind, coverage: covered,
                                    confidence: covered.map { $0 * 1e-290 }).status == .converged)
        for bad in [Double.nan, .infinity, -.infinity] {
            var values = wind
            values[1].y = bad
            #expect(throws: RefractionError.self) {
                try Lens.analyzeFit(side: 3, offsets: values, coverage: covered)
            }
        }
    }
}
