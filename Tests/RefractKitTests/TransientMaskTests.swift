import AppKit
import CoreImage
import Testing
@testable import RefractKit

@Suite @MainActor struct TransientMaskTests {
    @Test func retirementCannotRetainAVisibleMaskOrMap() throws {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let mask = try #require(SurfaceWriter.transparentPixel)
        #expect(mask.width == 1 && mask.height == 1)
        #expect(mask.alphaInfo == .premultipliedLast)
        let data = try #require(mask.dataProvider?.data)
        #expect(data as Data == Data(repeating: 0, count: 4))

        let image = try Lens.sphericalCap(side: 160, radius: 80, aperture: 40, distance: 4, index: 1.1)
        let field = try #require(FieldEncoder.encode(image).field)
        let filter = try #require(CIFilter(name: "CIGlassDistortion"))
        filter.name = "refraction"
        let layer = CALayer()
        layer.backgroundFilters = [filter]
        let gate = CALayer()
        gate.opacity = 0
        let input = "backgroundFilters.refraction.inputTexture"
        let writer = SurfaceWriter(surface: layer, aperture: gate, side: 160, correction: 1, keepAperture: true)
        let first = writer.placed(field, at: .zero)
        let step = try #require(ExposureStep(before: 0, after: 1, switchAt: CACurrentMediaTime() + 1,
                                            interval: 1 / 60))
        #expect(first.show(step))
        first.retire()
        #expect((gate.contents as AnyObject?) === mask)
        #expect(gate.animation(forKey: "refractionPair") == nil)
        #expect(writer.previousMap == nil)
        #expect(!first.show(opacity: 1))

        for index in 0..<32 {
            let position = CGPoint(x: index % 6, y: 2)
            let next = try #require(writer.tryTranslate(field, to: position))
            #expect(layer.value(forKeyPath: input) != nil)
            #expect(next.show(opacity: 0.75))
            first.retire()
            #expect(gate.opacity == 0.75)
            #expect((gate.contents as AnyObject?) !== mask && gate.contents != nil)
            next.retire()
            #expect((gate.contents as AnyObject?) === mask)
            #expect(layer.value(forKeyPath: input) == nil)
        }
        writer.close()
        #expect(gate.opacity == 0 && gate.contents == nil)
        let renewed = writer.placed(field, at: .zero)
        #expect(renewed.show(opacity: 1))
        writer.invalidate()
        #expect(gate.opacity == 0 && gate.contents == nil)
        #expect(!renewed.show(step))
    }
}
