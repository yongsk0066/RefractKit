import Foundation
import Metal
import RefractKit
import RefractKitMetal

enum Shape: Int, Sendable {
    case round, ridge
}

/// Build one matched pair for a change in shape or point size. Moving
/// the view reuses the result, including the GPU storage it owns.
actor Materials {
    private var cached: (Shape, EncodedField)?
    private var ridge: Ridge?
    private var pools: [Int: FieldPool] = [:]
    private var active: Task<EncodedField, Error>?

    func field(_ shape: Shape, side: Int) async throws -> EncodedField {
        try Task.checkCancellation()
        guard [120, 160, 200].contains(side) else { throw RefractionError.invalidParameter("side") }
        // Round needs no GPU storage. It can replace a cancelled Ridge
        // while the driver still owns the previous command.
        if shape == .round {
            if let (kind, field) = cached, kind == shape && field.side == side { return field }
            let field = try await prepare(shape, side: side)
            try Task.checkCancellation()
            cached = (shape, field)
            return field
        }
        // Keep at most one Ridge command in flight. A caller that lost
        // its attachment must not allocate another pair after resuming.
        while let active {
            _ = await active.result
            try Task.checkCancellation()
        }
        if let (kind, field) = cached, kind == shape && field.side == side { return field }
        let job = Task { [self] in
            defer { active = nil }
            try Task.checkCancellation()
            let field = try await prepare(shape, side: side)
            try Task.checkCancellation()
            cached = (shape, field)
            return field
        }
        active = job
        let field = try await withTaskCancellationHandler {
            try await job.value
        } onCancel: {
            job.cancel()
        }
        try Task.checkCancellation()
        return field
    }

    private func prepare(_ shape: Shape, side: Int) async throws -> EncodedField {
        let scale = Double(side) / 160
        let range = 136 * scale * scale
        let field: EncodedField
        switch shape {
        case .round:
            let cap = try Lens.sphericalCap(
                side: side, radius: Double(side) * 0.70, aperture: Double(side) * 0.35,
                distance: 90 * scale, index: 1.1
            )
            guard let encoded = try FieldEncoder.encode(cap, range: 0...range).field else {
                throw RefractionError.emptyDomain
            }
            field = encoded
        case .ridge:
            if ridge == nil { ridge = try Ridge() }
            guard let ridge, let command = ridge.queue.makeCommandBuffer() else {
                throw RefractionError.allocation
            }
            let pool = try pools[side] ?? FieldPool(device: ridge.queue.device, side: side)
            pools[side] = pool
            let written = try ridge.encode(pool: pool, into: command)
            field = try await withCheckedThrowingContinuation { continuation in
                command.addCompletedHandler { buffer in
                    guard buffer.status == .completed,
                          let encoded = written.encodedField(opticalScale: 2 * range) else {
                        continuation.resume(throwing: RefractionError.invalidImage)
                        return
                    }
                    continuation.resume(returning: encoded)
                }
                command.commit()
            }
        }
        return field
    }
}

struct Ridge {
    let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let codes: MTLBuffer

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let url = Bundle.module.url(forResource: "Ridge", withExtension: "metal") else {
            throw RefractionError.allocation
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        guard let kernel = library.makeFunction(name: "ridge") else { throw RefractionError.filter }
        pipeline = try device.makeComputePipelineState(function: kernel)
        let table = FieldEncoder.heightCodes.withUnsafeBytes { bytes -> MTLBuffer? in
            guard let start = bytes.baseAddress else { return nil }
            return device.makeBuffer(bytes: start, length: bytes.count, options: .storageModeShared)
        }
        guard let table else { throw RefractionError.allocation }
        codes = table
        self.queue = queue
    }

    func encode(pool: FieldPool, into command: MTLCommandBuffer) throws -> FieldOutput {
        let pair = try pool.reserve()
        return try pair.encode(into: command, mapIndex: 0, maskIndex: 1) { encoder in
            write(side: pool.side, to: encoder)
        }
    }

    func write(side: Int, to encoder: MTLComputeCommandEncoder) {
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(codes, offset: 0, index: 0)
        var count = UInt32(codes.length / 2)
        encoder.setBytes(&count, length: MemoryLayout<UInt32>.size, index: 1)
        let width = pipeline.threadExecutionWidth
        let rows = min(8, pipeline.maxTotalThreadsPerThreadgroup / width)
        encoder.dispatchThreads(MTLSize(width: side, height: side, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: width, height: rows, depth: 1))
    }
}
