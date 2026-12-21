import Testing
@testable import RefractKit

@Suite struct EncodingReportTests {
    @Test func everyCodeRoundTrips() throws {
        let profile = EncodingProfile.v1
        #expect(profile.rawValue == 1)
        let data = FieldEncoder.heightCodes
        #expect(profile.rawValue == SurfaceSpec.profileVersion)
        #expect(data.count == profile.codeCount * profile.bytesPerCode)
        var mismatched = 0
        for i in 0..<profile.codeCount {
            let gray = data[2*i], alpha = data[2*i + 1]
            let decoded = try profile.normalizedHeight(gray: gray, alpha: alpha)
            let ref = FieldEncoder.lookup[i]
            if gray != ref.gray || alpha != ref.alpha || decoded != ref.height { mismatched += 1 }
        }
        #expect(mismatched == 0)
        #expect(try profile.codeIndex(for: 0.5) == 65536)
        #expect(try profile.normalizedHeight(gray: 0, alpha: 0) == 0)
        #expect(throws: RefractionError.self) { try profile.normalizedHeight(gray: 2, alpha: 1) }
        #expect(throws: RefractionError.self) { try profile.codeIndex(for: .nan) }
    }

    @Test func exactStaticContract() throws {
        let field = try OpticalField(side: 2, spacing: 0.5, potential: [2, 2.1, 3, 4],
                                     coverage: [0.5, 0.1, 1, 0.00001])
        let r = try FieldEncoder.analyze(field, range: 0...4, previous: (field, 1.0 / 60))
        #expect(r.edge?.count == 2)
        #expect(r.driftPerSecond?.maximum == 0)
        #expect(try #require(r.normalizedHeight).maximum == r.encoding.maximumError)
        #expect(try #require(r.potential).maximum == r.encoding.maximumError * 8)
        #expect(try #require(r.coverage).maximum <= 0.5 / 255)
        #expect(try #require(r.edge).maximum <= r.encoding.maximumError * 32)
    }

    @Test func ratesOnlyAtSharedEdges() throws {
        let a = try OpticalField(side: 2, potential: [1, 2, 3, 4], coverage: [1, 1, 0, 0])
        let b = try OpticalField(side: 2, potential: [1, 2.01, 3, 4], coverage: [1, 1, 1, 1])
        let c = try FieldEncoder.analyze(b, range: 0...5, previous: (a, 1.0 / 60))
        let d = try FieldEncoder.analyze(b, range: 0...5, previous: (a, 1.0 / 120))
        let rate = try #require(c.driftPerSecond)
        #expect(rate.count == 1 && rate.rms > 0)
        #expect(d.driftPerSecond?.rms == 2 * rate.rms)
        #expect(throws: RefractionError.self) { try FieldEncoder.analyze(b, previous: (a, 1)) }
        #expect(throws: RefractionError.self) { try FieldEncoder.analyze(b, range: 0...5, previous: (a, 0)) }
    }

    @Test func noRasterHasNoStatistics() throws {
        let blank = try OpticalField(side: 2, potential: [2, 2, 2, 2], coverage: [1, 1, 1, 1])
        let r = try FieldEncoder.analyze(blank, validation: [OffsetSample(point: .zero, offset: .zero)])
        #expect(r.encoding.field == nil && r.normalizedHeight == nil && r.potential == nil)
        #expect(r.edge == nil && r.driftPerSecond == nil)
        #expect(r.validation.missingVectors == 1)
    }
}
