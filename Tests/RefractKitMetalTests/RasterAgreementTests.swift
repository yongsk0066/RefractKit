import CoreImage
import Foundation
import Metal
import Testing
@testable import RefractKit
import RefractKitMetal

/// Compares interpreted pixels after CI and reads only the active mask bytes.
/// The CPU and GPU have different channel orders and may have different row pitches.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice()?.hasUnifiedMemory == true))
struct RasterAgreementTests {
    @Test func oddSidesAndRepeatedReservations() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let source = """
            #include <metal_stdlib>
            using namespace metal;
            kernel void unpack(texture2d<float, access::write> map [[texture(4)]],
                               texture2d<float, access::write> mask [[texture(5)]],
                               device const uchar2 *codes [[buffer(0)]],
                               constant uint &bias [[buffer(1)]],
                               uint2 p [[thread_position_in_grid]]) {
                uint i = p.x + map.get_width() * p.y;
                uint index = (i * 7919u + bias) & 65535u;
                float2 pair = float2(codes[index]) / 255.f;
                map.write(float4(pair.xxx, pair.y), p);
                mask.write(float4(float((i + bias) & 255u) / 255.f), p);
            }
            """
        let library = try device.makeLibrary(source: source, options: nil)
        let pipeline = try device.makeComputePipelineState(function: #require(library.makeFunction(name: "unpack")))
        let lookup = try FieldEncoder.heightCodes.withUnsafeBytes { data in
            let address = try #require(data.baseAddress)
            return try #require(device.makeBuffer(bytes: address, length: data.count,
                                           options: .storageModeShared))
        }
        let ci = CIContext(mtlDevice: device, options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        for n in [17, 65, 257] {
            let pool = try FieldPool(device: device, side: n)
            for pattern: UInt32 in [0, 65535, 1, 128] {
                try autoreleasepool {
                    let base = Int(pattern)
                    let heights = (0..<(n*n)).map { Double(($0 * 7919 + base) & 65535) / 131071.0 }
                    let mask = (0..<(n*n)).map { UInt8(($0 + base) & 255) }
                    let field = try OpticalField(side: n, potential: heights,
                                                 coverage: mask.map { Double($0) / 255 })
                    let cpu = try #require(FieldEncoder.encode(field, range: 0...0.5).field)
                    let command = try #require(queue.makeCommandBuffer())
                    let reservation = try pool.reserve()
                    let result = try reservation.encode(into: command, mapIndex: 4, maskIndex: 5) { encoder in
                        encoder.setComputePipelineState(pipeline)
                        encoder.setBuffer(lookup, offset: 0, index: 0)
                        var constant = pattern
                        encoder.setBytes(&constant, length: 4, index: 1)
                        encoder.dispatchThreads(MTLSize(width: n, height: n, depth: 1),
                                                threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                    }
                    command.commit()
                    command.waitUntilCompleted()
                    let gpu = try #require(result.encodedField(opticalScale: cpu.opticalScale))
                    func raster(_ field: EncodedField) -> Data {
                        var data = Data(count: n*n*4)
                        data.withUnsafeMutableBytes { raw in
                            ci.render(field.map, toBitmap: raw.baseAddress!, rowBytes: 4*n,
                                      bounds: field.map.extent, format: .RGBA8, colorSpace: nil)
                        }
                        return data
                    }
                    #expect(raster(cpu) == raster(gpu))
                    for product in [cpu, gpu] {
                        let bytes = try #require(product.aperture.dataProvider?.data) as Data
                        let pitch = product.layout.maskBytesPerRow
                        let same = mask.indices.allSatisfy { bytes[($0 / n) * pitch + $0 % n] == mask[$0] }
                        #expect(same)
                    }
                }
            }
        }
    }
}
