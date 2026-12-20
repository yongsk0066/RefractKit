import Foundation
import Metal
import RefractKit
import RefractKitMetal

@MainActor
struct MapRenderer {
    private let pool: FieldPool
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let codes: MTLBuffer

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let url = Bundle.module.url(forResource: "Loupe", withExtension: "metal")
        else { throw RefractionError.allocation }
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        guard let write = library.makeFunction(name: "writeLoupe") else { throw RefractionError.filter }
        let table = FieldEncoder.heightCodes
        let buffer = table.withUnsafeBytes { bytes -> MTLBuffer? in
            guard let address = bytes.baseAddress else { return nil }
            return device.makeBuffer(bytes: address, length: bytes.count, options: .storageModeShared)
        }
        guard let buffer else { throw RefractionError.allocation }
        codes = buffer
        pool = try FieldPool(device: device, side: 160)
        self.queue = queue
        pipeline = try device.makeComputePipelineState(function: write)
    }

    func draw(offset: Float, completion: @escaping @MainActor @Sendable (EncodedField?) -> Void) throws {
        let reservation = try pool.reserve()
        guard let command = queue.makeCommandBuffer() else { throw RefractionError.allocation }
        let output = try reservation.encode(into: command, mapIndex: 0, maskIndex: 1) { encoder in
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(codes, offset: 0, index: 0)
            var x = offset
            var count = UInt32(codes.length / 2)
            encoder.setBytes(&x, length: MemoryLayout<Float>.size, index: 1)
            encoder.setBytes(&count, length: MemoryLayout<UInt32>.size, index: 2)
            let width = pipeline.threadExecutionWidth
            let rows = min(8, pipeline.maxTotalThreadsPerThreadgroup / width)
            encoder.dispatchThreads(MTLSize(width: pool.side, height: pool.side, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: width, height: rows, depth: 1))
        }
        command.addCompletedHandler { finished in
            let field = finished.status == .completed ? output.encodedField(opticalScale: 272) : nil
            Task { @MainActor in completion(field) }
        }
        command.commit()
    }
}
