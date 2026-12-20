import Testing
@testable import RefractKit

@Suite struct WeightedFitTests {
    @Test func unequalWeightsOnAClockwiseCycle() throws {
        // Offset means on the four clockwise edges are all one.
        // The least-squares correction splits a mismatch of four in inverse
        // proportion to the edge weights [1, 2, 3, 1]. The bottom left is pinned.
        let fit = try Lens.fit(side: 2, offsets: [SIMD2(1, 1), SIMD2(1, -1),
                                                 SIMD2(-1, 1), SIMD2(-1, -1)],
                               coverage: [1, 1, 1, 1], confidence: [1, 2, 4, 3])
        let factor = 24.0 / 17.0
        let expected = [1 - factor, 2 - 2 * factor, 0, 3 - 2.5 * factor]
        for (actual, ideal) in zip(fit.field.potential, expected) {
            #expect(abs(actual - ideal) < 1e-10)
        }
        #expect(abs(fit.maximum - factor) < 1e-10)
        #expect(fit.components == 1 && fit.isolatedSamples == 0)
    }

    @Test func invalidConfidenceIsRejectedEvenOutsideTheAperture() {
        #expect(throws: RefractionError.invalidSample("confidence", index: 1)) {
            try Lens.fit(side: 2, offsets: Array(repeating: .zero, count: 4),
                         coverage: [1, 0, 0, 1], confidence: [1, .nan, 1, 0])
        }
    }

    @Test func globalConfidenceScaleDoesNotChangeTheSolution() throws {
        let offsets = Array(repeating: SIMD2<Double>(1, -2), count: 4)
        for weight in [1e-280, 1e-12, 1, 1e180, 1e280] {
            let fit = try Lens.fit(side: 2, offsets: offsets, coverage: [1, 1, 1, 1],
                                   confidence: Array(repeating: weight, count: 4))
            #expect(fit.iterations > 0)
            for (value, reference) in zip(fit.field.potential, [-2.0, -1, 0, 1]) {
                #expect(abs(value - reference) < 1e-12)
            }
            #expect(fit.rms < 1e-12)
        }
    }

    @Test func separateComponentsKeepTheirOwnConfidenceScale() throws {
        let grid: [Double] = [1, 1, 0, 1, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0]
        let weights: [Double] = [1e-260, 1e-260, 0, 1e300, 0, 0, 0, 0, 0, 1e160, 1e160, 0, 0, 0, 0, 0]
        let fit = try Lens.fit(side: 4, offsets: Array(repeating: SIMD2(1, 0), count: 16),
                               coverage: grid, confidence: weights)
        #expect(fit.components == 2)
        #expect(fit.isolatedSamples == 1)
        #expect(abs(fit.field.potential[1] - 1) < 1e-12)
        #expect(abs(fit.field.potential[10] - 1) < 1e-12)
        #expect(fit.maximum < 1e-12)
    }

    @Test func aWeakEdgeStillConstrainsItsLeaf() throws {
        for weight in [1e-10, 1e-18, 1e-140, 1e-260] {
            let fit = try Lens.fit(side: 2, offsets: Array(repeating: SIMD2(1, 1), count: 4),
                                   coverage: [0, 1, 1, 1], confidence: [0, weight, 1, 1])
            #expect(abs(fit.field.potential[1] - 2) < 1e-10)
            #expect(fit.maximum < 1e-10)
        }
    }

    @Test func aWeakBridgeStillConnectsBothHalves() throws {
        let row = [Double](repeating: 1, count: 5) + [Double](repeating: 0, count: 20)
        let offsets = Array(repeating: SIMD2<Double>(1, 0), count: 25)
        var weights = row
        weights[2] = 1e-12
        let fit = try Lens.fit(side: 5, offsets: offsets, coverage: row, confidence: weights)
        #expect(fit.components == 1)
        #expect(fit.maximum < 1e-8)
        #expect(abs(fit.field.potential[4] - 4) < 1e-8)
    }

    @Test func weightedRMSRetainsTinyContributionsBetweenIslands() throws {
        // The light square carries a unit vortex. The heavy square is flat.
        // The ratio of squared weights underflows, but the RMS is representable.
        var confidence = [Double](repeating: 0, count: 25)
        for i in [0, 1, 5, 6] { confidence[i] = 1e-260 }
        for i in [3, 4, 8, 9] { confidence[i] = 1e160 }
        var offsets = [SIMD2<Double>](repeating: .zero, count: 25)
        offsets[0] = [1, 1]
        offsets[1] = [1, -1]
        offsets[5] = [-1, 1]
        offsets[6] = [-1, -1]
        let fit = try Lens.fit(side: 5, offsets: offsets,
                               coverage: confidence.map { $0 > 0 ? 1 : 0 }, confidence: confidence)
        #expect(fit.components == 2)
        #expect(fit.maximum == 1)
        #expect(abs(fit.rms / 1e-210 - 1) < 1e-12)
    }

    @Test func opposingOffsetsConstrainTwoWeakBridges() throws {
        // A rectangular loop. Four of its twelve edges have low confidence.
        // Clockwise circulation is eight, shared in inverse weight order.
        for low in [1e-3, 1e-10, 1e-14, 1e-40, 1e-200] {
            var confidence = [Double](repeating: 0, count: 25)
            var offsets = [SIMD2<Double>](repeating: .zero, count: 25)
            for i in 0..<5 {
                confidence[i] = i == 2 ? low : 1
                confidence[i + 10] = confidence[i]
                offsets[i] = [1, 0]
                offsets[i + 10] = [-1, 0]
            }
            confidence[5] = 1
            confidence[9] = 1
            let fit = try Lens.fit(side: 5, offsets: offsets,
                                   coverage: confidence.map { $0 > 0 ? 1 : 0 }, confidence: confidence)
            let weak = 2 / (1 + 2 * low)
            let strong = low * weak
            let expected = [1 - strong, 1 - weak, 1 - weak, 1 - strong]
            #expect(fit.edges == 12 && fit.components == 1)
            #expect(abs(fit.maximum - weak) < 1e-8)
            #expect(fit.field.potential[10] == 0)
            for i in 0..<4 {
                let step = fit.field.potential[i + 1] - fit.field.potential[i]
                #expect(abs(step - expected[i]) < 1e-8)
            }
        }
    }

    @Test func weakSamplesDoNotStallExactGradientFields() throws {
        for side in [3, 11] {
            let count = side * side
            let covered = (0..<count).map { side == 3 || $0 < side ? 1.0 : 0 }
            var weights = covered
            weights[side == 3 ? 0 : side / 2] = 1e-200
            let fit = try Lens.fit(side: side, spacing: 0.25,
                                   offsets: Array(repeating: SIMD2(1, 2), count: count),
                                   coverage: covered, confidence: weights)
            #expect(fit.maximum < 1e-8)
            #expect(fit.components == 1)
        }
    }

    @Test func aWeakColumnCanCarryTheEntireGradient() throws {
        // The horizontal constraints have extremely small weights. The
        // vertical edges fix each column but leave its offset unknown.
        for w in [1e-40, 1e-120, 1e-240] {
            let fit = try Lens.fit(side: 3, offsets: Array(repeating: SIMD2(1, 0), count: 9),
                                   coverage: Array(repeating: 1, count: 9),
                                   confidence: [1, w, 1, 1, w, 1, 1, w, 1])
            for i in 0..<9 {
                #expect(abs(fit.field.potential[i] - Double(i % 3)) < 1e-8)
            }
            #expect(fit.maximum < 1e-8)
        }
    }

    @Test func verticalLoadAcrossAWeakColumn() throws {
        // The three middle-row potentials agree. Relative to that row
        // the top values obey 3v - 2u = 1 and u = w(v - u).
        for w in [1e-4, 1e-6, 1e-8, 1e-14, 1e-100, 1e-300] {
            let weak = (0..<9).map { $0 % 3 == 1 }
            let fit = try Lens.fit(side: 3,
                                   offsets: weak.map { $0 ? SIMD2(0, 1) : .zero },
                                   coverage: [Double](repeating: 1, count: 9),
                                   confidence: weak.map { $0 ? w : 1 })
            let u = w / (3 + w), v = (1 + w) / (3 + w)
            let expected = [2 * u, v + u, 2 * u, u, u, u, 0, u - v, 0]
            for (x, y) in zip(fit.field.potential, expected) {
                #expect(abs(x - y) < 1e-9)
            }
        }
    }

    @Test func offsetsSurviveSquaredNormRange() throws {
        for d in [1e-200, 1e-163, 1e160, 1e204] {
            let fit = try Lens.fit(side: 2, offsets: Array(repeating: SIMD2(d, 2 * d), count: 4),
                                   coverage: [1, 1, 1, 1])
            for (x, y) in zip(fit.field.potential, [2.0, 3.0, 0.0, 1.0]) {
                #expect(abs(x / d - y) < 1e-10)
            }
        }
    }

    @Test func failedFitReportsTheGridResidual() throws {
        // With no iterations the residual equals the load. The lower left
        // pin removes one term. The two horizontal edges have different weights.
        for w in [1.0, 1e-4] {
            do {
                _ = try Lens.fit(side: 2, spacing: 2, offsets: Array(repeating: SIMD2(1, 0), count: 4),
                                 coverage: [1, 1, 1, 1], confidence: [1, 1, 1, w], iterationLimit: 0)
                Issue.record("Unexpected convergence")
            } catch RefractionError.didNotConverge(let count, let residual) {
                #expect(count == 0)
                #expect(abs(residual - (2 + w * w).squareRoot() / 2) < 1e-12)
            }
        }
    }

    @Test func aThinColumnPreservesTheSearchDirection() throws {
        // A half-point step on each side of the central column gives
        // an exact potential. Only edges touching this column are weak.
        let n = 11
        let points = 0..<(n * n)
        let fit = try Lens.fit(side: n,
            offsets: points.map { SIMD2($0 % n == n / 2 ? 1 : 0, 0) },
            coverage: Array(repeating: 1, count: n * n),
            confidence: points.map { $0 % n == n / 2 ? 1e-5 : 1 })
        for i in points {
            let expected = i % n < n / 2 ? 0.0 : (i % n == n / 2 ? 0.5 : 1)
            #expect(abs(fit.field.potential[i] - expected) < 1e-8)
        }
    }
}
