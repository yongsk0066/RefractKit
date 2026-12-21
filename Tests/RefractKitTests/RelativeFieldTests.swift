import AppKit
import CoreImage
import Testing
@_spi(FramePlacement) @testable import RefractKit

@Suite @MainActor struct RelativeFieldTests {
    @Test func replaceRangeWithoutChangingTheAnchor() throws {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for side in [80, 120, 160, 200, 240] {
            let surface = CALayer(), gate = CALayer()
            let filter = try #require(CIFilter(name: "CIGlassDistortion"))
            filter.name = "refraction"
            let factor = side == 80 ? 1.09 : 1.0
            let writer = SurfaceWriter(surface: surface, aperture: gate, side: side, correction: factor)
            let shape = try Lens.sphericalCap(side: side, radius: 80, aperture: 38, distance: 4, index: 1.1)
            let result = try FieldEncoder.encode(shape)
            let field = try #require(result.field)
            func sample(_ scale: Double, extra: Int = 0) -> EncodedField {
                EncodedField(side: side + extra, opticalScale: scale, layout: field.layout,
                             map: field.map, aperture: field.aperture)
            }
            let gain = field.opticalScale
            let other = sample(1.3 * gain)
            filter.setValue(factor * gain, forKey: kCIInputScaleKey)
            surface.backgroundFilters = [filter]
            func checkGain(_ scale: Double) throws {
                let actual = try #require(surface.value(forKeyPath: "backgroundFilters.refraction.inputScale") as? NSNumber)
                #expect(abs(actual.doubleValue - scale * factor) <= 1e-6 * max(1, scale))
                #expect(writer.installedScale == scale * factor)
            }
            let edge = CGFloat(side) * 6 / 160
            let delta = CGPoint(x: -edge, y: edge)
            var allocations = 0
            func allocate() -> EncodedField { allocations += 1; return other }
            #expect(writer.tryPlaceRelative(allocate(), at: .zero) == nil)
            let original = writer.placed(field, at: .zero)
            #expect(original.show(opacity: 1))
            #expect(!writer.canTranslate(to: delta, opticalScale: other.opticalScale))
            #expect(writer.tryTranslate(other, to: delta) == nil)
            for bad in [CGFloat.nan, .infinity, edge.nextUp, (-edge).nextDown] {
                #expect(writer.tryPlaceRelative(allocate(), at: CGPoint(x: bad, y: 0)) == nil)
            }
            #expect(allocations == 0)
            #expect(writer.tryPlaceRelative(sample(gain, extra: 1), at: .zero) == nil)
            #expect(writer.tryPlaceRelative(nil, at: .zero) == nil)
            for bad in [Double.nan, .infinity, -1, 0] {
                #expect(writer.tryPlaceRelative(sample(bad), at: .zero) == nil)
            }
            try checkGain(gain)
            #expect(gate.opacity == 1 && gate.contents != nil)
            let next = try #require(writer.tryPlaceRelative(allocate(), at: delta))
            #expect(allocations == 1)
            #expect(gate.opacity == 0)
            #expect(next.show(opacity: 0.75))
            original.retire()
            #expect(gate.opacity == 0.75)
            #expect(gate.position == CGPoint(x: CGFloat(side) / 2 - edge, y: CGFloat(side) / 2 + edge))
            try checkGain(other.opticalScale)
            #expect(writer.canTranslate(to: .zero, opticalScale: other.opticalScale))
            #expect(!writer.canTranslate(to: .zero, opticalScale: gain))
            #expect(writer.tryTranslate(field, to: .zero) == nil)
            let back = try #require(writer.tryPlaceRelative(field, at: CGPoint(x: edge, y: -edge)))
            #expect(back.show(opacity: 1))
            next.retire()
            try checkGain(gain)
            let same = try #require(writer.tryPlaceRelative(field, at: .zero))
            #expect(same.show(opacity: 1))
            try checkGain(gain)
            // A nested placement wins even if its origin and scale match.
            var replacement: Exposure?
            func reenter() -> EncodedField {
                replacement = writer.placed(field, at: .zero)
                return other
            }
            #expect(writer.tryPlaceRelative(reenter(), at: .zero) == nil)
            let newer = try #require(replacement)
            #expect(newer.show(opacity: 1))
            same.retire()
            #expect(gate.opacity == 1)
            try checkGain(gain)
            // Invalidation during lazy construction must close the placement.
            func stale() -> EncodedField { writer.requirePlacement(); return other }
            #expect(writer.tryPlaceRelative(stale(), at: .zero) == nil)
            try checkGain(gain)
            newer.retire()
            writer.invalidate()
            #expect(writer.tryPlaceRelative(allocate(), at: .zero) == nil)
            #expect(allocations == 1 && gate.contents == nil)
        }
    }
}
