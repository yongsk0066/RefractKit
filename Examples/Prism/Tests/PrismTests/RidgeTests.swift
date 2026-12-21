import Foundation
import Metal
import RefractKit
import Testing
@testable import Prism

@Suite(.enabled(if: MTLCreateSystemDefaultDevice()?.hasUnifiedMemory == true))
@MainActor
struct RidgeTests {
    @Test func compareBothOutputsToTheReferenceCapsule() async throws {
        let renderer = try Ridge()
        for side in [120, 160, 200] {
            func texture(_ format: MTLPixelFormat) throws -> MTLTexture {
                let spec = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: format, width: side, height: side, mipmapped: false
                )
                spec.usage = .shaderWrite
                spec.storageMode = .shared
                return try #require(renderer.queue.device.makeTexture(descriptor: spec))
            }
            let height = try texture(.bgra8Unorm)
            let mask = try texture(.r8Unorm)
            let command = try #require(renderer.queue.makeCommandBuffer())
            let encoder = try #require(command.makeComputeCommandEncoder())
            encoder.setTexture(height, index: 0)
            encoder.setTexture(mask, index: 1)
            renderer.write(side: side, to: encoder)
            encoder.endEncoding()
            await withCheckedContinuation { (end: CheckedContinuation<Void, Never>) in
                command.addCompletedHandler { _ in end.resume() }
                command.commit()
            }
            try #require(command.status == .completed)
            let region = MTLRegionMake2D(0, 0, side, side)
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            var alpha = [UInt8](repeating: 0, count: side * side)
            height.getBytes(&pixels, bytesPerRow: side * 4, from: region, mipmapLevel: 0)
            mask.getBytes(&alpha, bytesPerRow: side, from: region, mipmapLevel: 0)
            let codes = [UInt8](FieldEncoder.heightCodes)
            let levels = codes.count / 2
            let spacing = 160.0 / Double(side)
            let radius = 31 + spacing * 2.25
            var maskError = 0, wrongCode = 0, nearest = 0
            for i in 0..<(side * side) {
                let x = (Double(i % side) + 0.5) * spacing - 80
                let y = (Double(i / side) + 0.5) * spacing - 80
                let axial = max(0, abs(2 * x - y) / sqrt(5.0) - 28)
                let radial = (x + 2 * y) / sqrt(5.0)
                let d2 = axial * axial + radial * radial
                let t = min(1, max(0, 0.5 + (31 - sqrt(d2)) / spacing))
                let coverage = Int((255 * t * t * (3 - 2 * t)).rounded())
                maskError = max(maskError, abs(coverage - Int(alpha[i])))
                let h = max(0, radius * radius - d2) / 2720
                let index = Int((h * Double(levels - 1)).rounded())
                func matches(_ k: Int) -> Bool {
                    k >= 0 && k < levels && pixels[i * 4] == codes[k * 2]
                        && pixels[i * 4 + 1] == codes[k * 2] && pixels[i * 4 + 2] == codes[k * 2]
                        && pixels[i * 4 + 3] == codes[k * 2 + 1]
                }
                // Float and Double can choose adjacent entries at a half step.
                if matches(index) { nearest += 1 }
                else if !matches(index - 1) && !matches(index + 1) { wrongCode += 1 }
            }
            #expect(wrongCode == 0)
            #expect(nearest > side * side * 99 / 100)
            #expect(maskError <= 1)
        }
    }

    @Test func cancelledRequestsCannotReplaceTheLatestSelection() async throws {
        let maker = Materials()
        let old = (0..<64).map { n in
            Task { try await maker.field(.ridge, side: [120, 200][n % 2]) }
        }
        for request in old { request.cancel() }
        let latest = try await maker.field(.ridge, side: 160)
        for request in old { _ = await request.result }
        #expect(latest.side == 160 && latest.opticalScale == 272)
    }
}
