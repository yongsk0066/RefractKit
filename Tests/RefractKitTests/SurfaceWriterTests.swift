import AppKit
import CoreImage
import Testing
@testable import RefractKit

@Suite @MainActor struct SurfaceWriterTests {
    @Test func placementAndRetirement() throws {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for side in [80, 120, 160, 200, 240] {
            let material = CALayer()
            let aperture = CALayer()
            let filter = try #require(CIFilter(name: "CIGlassDistortion"))
            filter.name = "refraction"
            material.backgroundFilters = [filter]
            let cap = try Lens.sphericalCap(side: side, radius: 80, aperture: 38, distance: 4, index: 1.1)
            let encoding = try FieldEncoder.encode(cap)
            let field = try #require(encoding.field)
            let writer = SurfaceWriter(surface: material, aperture: aperture, side: side, correction: 1)
            let scale = field.opticalScale
            let margin = CGFloat(side) * 6 / 160
            #expect(!writer.canTranslate(to: .zero, opticalScale: scale))
            let first = writer.placed(field, at: .zero)
            #expect(first.show(opacity: 0.75))
            #expect(aperture.opacity == 0.75)
            #expect(!writer.canTranslate(to: .zero, opticalScale: scale.nextUp))
            for direction: CGFloat in [-1,1] {
                for axis: CGPoint in [CGPoint(x: 1,y: 0), CGPoint(x: 0,y: 1), CGPoint(x: 1,y: 1)] {
                    let inside = CGPoint(x: axis.x * direction * margin, y: axis.y * direction * margin)
                    let outside = CGPoint(x: axis.x * direction * margin.nextUp, y: axis.y * direction * margin.nextUp)
                    #expect(writer.canTranslate(to: inside, opticalScale: scale))
                    #expect(!writer.canTranslate(to: outside, opticalScale: scale))
                    #expect(writer.tryTranslate(field, to: outside) == nil)
                }
            }
            let offset = CGPoint(x: margin, y: -margin)
            guard let next = writer.tryTranslate(field, to: offset) else {
                Issue.record("Boundary translation rejected")
                continue
            }
            let step = try #require(ExposureStep(before: 0, after: 0.8, switchAt: CACurrentMediaTime() + 1,
                                                 interval: 1.0 / 60))
            #expect(next.show(step))
            first.retire()
            #expect(!first.show(opacity: 1))
            #expect(aperture.opacity == 0.8)
            let half = CGFloat(side) / 2
            #expect(aperture.position == CGPoint(x: half + margin, y: half - margin))
            let anim = try #require(aperture.animation(forKey: "refractionPair") as? CAKeyframeAnimation)
            #expect(anim.calculationMode == .discrete && anim.keyTimes == [0, 0.5, 1])
            #expect(anim.duration == 2 * step.interval)
            #expect(anim.fillMode == .backwards)
            next.retire()
            #expect(aperture.contents == nil && aperture.opacity == 0)
            #expect(!next.show(opacity: 1))
            #expect(aperture.animation(forKey: "refractionPair") == nil)
            let previous = writer.placed(field, at: .zero)
            #expect(previous.show(opacity: 1))
            writer.close()
            #expect(aperture.contents == nil && aperture.opacity == 0)
            #expect(!previous.show(opacity: 1))
            #expect(!writer.canTranslate(to: .zero, opticalScale: field.opticalScale))
            let final = writer.placed(field, at: .zero)
            #expect(!final.show(opacity: .nan))
            #expect(final.show(opacity: 1))
            writer.invalidate()
            #expect(!final.show(opacity: 1))
            #expect(!writer.canTranslate(to: .zero, opticalScale: scale))
            #expect(aperture.contents == nil)
        }
    }

    @Test func invalidStep() {
        #expect(ExposureStep(before: 0, after: 1, switchAt: 1, interval: 0) == nil)
        #expect(ExposureStep(before: 1, after: -1, switchAt: 1, interval: 1) == nil)
        #expect(ExposureStep(before: .nan, after: 0, switchAt: 1, interval: 1) == nil)
        #expect(ExposureStep(before: 0, after: 1, switchAt: .infinity, interval: 1) == nil)
    }

    @Test func cancellingAReplacementClosesTheOldMask() throws {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let surface = CALayer(), gate = CALayer()
        gate.opacity = 0
        let filter = try #require(CIFilter(name: "CIGlassDistortion"))
        filter.name = "refraction"
        surface.backgroundFilters = [filter]
        let writer = SurfaceWriter(surface: surface, aperture: gate, side: 80, correction: 1)
        let cap = try Lens.sphericalCap(side: 80, radius: 55, aperture: 26, distance: 22, index: 1.1)
        let a = try #require(FieldEncoder.encode(cap).field)
        let b = try #require(FieldEncoder.encode(cap, range: 0...16).field)
        let step = try #require(ExposureStep(before: 1, after: 0.75, switchAt: CACurrentMediaTime() + 1,
                                             interval: 1.0 / 60))
        let first = writer.placed(a, at: .zero)
        #expect(first.show(step))
        let next = writer.placed(b, at: CGPoint(x: 11, y: 12))
        #expect(gate.opacity == 0 && gate.animation(forKey: "refractionPair") == nil)
        next.retire()
        #expect(gate.opacity == 0 && gate.contents == nil)
        #expect(!next.show(opacity: 1))
        #expect(!first.show(opacity: 1))
        let current = writer.placed(a, at: .zero)
        #expect(current.show(opacity: 1))
        let pending = try #require(writer.tryTranslate(a, to: CGPoint(x: 2, y: 3)))
        #expect(gate.opacity == 0 && gate.contents == nil)
        pending.retire()
        #expect(gate.opacity == 0 && gate.contents == nil)
        #expect(surface.value(forKeyPath: "backgroundFilters.refraction.inputTexture") == nil)
        let fresh = try #require(writer.tryTranslate(a, to: .zero))
        #expect(fresh.show(opacity: 0.6))
        current.retire()
        pending.retire()
        #expect(gate.opacity == 0.6 && gate.contents != nil)
        writer.invalidate()
        #expect(!fresh.show(opacity: 1))
    }

    @Test(arguments: [false, true])
    func aRetiredHandleReleasesItsPendingMask(resetAnchor: Bool) throws {
        final class Owner {
            let bytes = UnsafeMutableRawPointer.allocate(byteCount: 80 * 80, alignment: 16)
            deinit { bytes.deallocate() }
        }
        let surface = CALayer(), gate = CALayer()
        let filter = try #require(CIFilter(name: "CIGlassDistortion"))
        filter.name = "refraction"
        surface.backgroundFilters = [filter]
        let writer = SurfaceWriter(surface: surface, aperture: gate, side: 80, correction: 1)
        weak var retained: Owner?
        let exposure = try autoreleasepool {
            let owner = Owner()
            retained = owner
            owner.bytes.initializeMemory(as: UInt8.self, repeating: 255, count: 80 * 80)
            let provider = try #require(CGDataProvider(dataInfo: Unmanaged.passRetained(owner).toOpaque(),
                                                       data: owner.bytes, size: 80 * 80) { ptr, _, _ in
                if let ptr { Unmanaged<Owner>.fromOpaque(ptr).release() }
            })
            let mask = try #require(EncodedField.coverage(width: 80, rowBytes: 80, provider: provider))
            let cap = try Lens.sphericalCap(side: 80, radius: 55, aperture: 26, distance: 22, index: 1.1)
            let field = try #require(FieldEncoder.encode(cap).field)
            let pending = EncodedField(side: 80, opticalScale: field.opticalScale,
                                       layout: field.layout, map: field.map, aperture: mask)
            return writer.placed(pending, at: .zero)
        }
        #expect(retained != nil)
        // Do not show the mask. This isolates retention by a pending exposure
        // from any independent reference Core Animation may still hold.
        if resetAnchor { writer.requirePlacement() }
        exposure.retire()
        #expect(retained == nil)
        #expect(!exposure.show(opacity: 1))
    }

    @Test func invalidatingAnAnchorDropsOnlyPendingWrites() throws {
        let surface = CALayer(), gate = CALayer()
        gate.opacity = 0
        let filter = try #require(CIFilter(name: "CIGlassDistortion"))
        filter.name = "refraction"
        surface.backgroundFilters = [filter]
        let writer = SurfaceWriter(surface: surface, aperture: gate, side: 80, correction: 1)
        let cap = try Lens.sphericalCap(side: 80, radius: 55, aperture: 26, distance: 22, index: 1.1)
        let field = try #require(FieldEncoder.encode(cap).field)
        _ = writer.placed(field, at: .zero)
        let pending = try #require(writer.tryTranslate(field, to: .zero))
        let input = "backgroundFilters.refraction.inputTexture"
        #expect(surface.value(forKeyPath: input) != nil)
        writer.requirePlacement()
        #expect(surface.value(forKeyPath: input) == nil)
        #expect(!pending.show(opacity: 1))
        let live = writer.placed(field, at: .zero)
        #expect(live.show(opacity: 0.8))
        writer.requirePlacement()
        pending.retire()
        #expect(gate.opacity == 0.8 && gate.contents != nil)
        live.retire()
        #expect(gate.opacity == 0 && gate.contents == nil)
    }

    @Test func aCancelledStaticPlacementDropsItsMap() throws {
        let material = CALayer()
        let filter = try #require(CIFilter(name: "CIGlassDistortion"))
        filter.name = "refraction"
        material.backgroundFilters = [filter]
        let writer = SurfaceWriter(surface: material, aperture: CALayer(), side: 80, correction: 1)
        let cap = try Lens.sphericalCap(side: 80, radius: 55, aperture: 26, distance: 22, index: 1.1)
        let field = try #require(FieldEncoder.encode(cap).field)
        let input = "backgroundFilters.refraction.inputTexture"
        material.setValue(field.map, forKeyPath: input)
        let pending = writer.placed(field, at: .zero)
        #expect(writer.previousMap === field.map)
        #expect(material.value(forKeyPath: input) != nil)
        writer.requirePlacement()
        pending.retire()
        #expect(!pending.show(opacity: 1))
        #expect(writer.previousMap == nil)
        #expect(material.value(forKeyPath: input) == nil)
    }
}
