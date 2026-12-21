import CoreImage
import Foundation
import Metal
import os
import Testing
@testable import RefractKit
import RefractKitMetal

@Test func maskDensityContract() {
    #expect(FieldPool.MaskScale.single.rawValue == 1)
    #expect(FieldPool.MaskScale.double.rawValue == 2)
}

@Suite(.enabled(if: MTLCreateSystemDefaultDevice()?.hasUnifiedMemory == true))
struct FieldPoolTests {
    private struct Fixture {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLComputePipelineState
        let pool: FieldPool

        init(side: Int = 17) throws {
            let device = try #require(MTLCreateSystemDefaultDevice())
            self.device = device
            queue = try #require(device.makeCommandQueue())
            let library = try device.makeLibrary(source: """
                #include <metal_stdlib>
                using namespace metal;
                kernel void gradient(texture2d<float, access::write> height [[texture(1)]],
                                     texture2d<float, access::write> mask [[texture(3)]],
                                     uint2 p [[thread_position_in_grid]]) {
                    if (p.x < height.get_width() && p.y < height.get_height()) {
                        float h = float(p.x) / float(height.get_width());
                        height.write(float4(h, h, h, 1), p);
                    }
                    mask.write(float4(1), p);
                }
                """, options: nil)
            let kernel = try #require(library.makeFunction(name: "gradient"))
            pipeline = try device.makeComputePipelineState(function: kernel)
            pool = try FieldPool(device: device, side: side, parameterBytes: 32)
        }

        func submit(_ scale: FieldPool.MaskScale, commit: Bool) throws -> (FieldOutput, MTLBuffer) {
            let buffer = try pool.reserve(maskScale: scale)
            guard let parameters = buffer.parameters else { throw RefractionError.allocation }
            let command = try #require(queue.makeCommandBuffer())
            let width = pool.side * scale.rawValue
            let result = try buffer.encode(into: command, mapIndex: 1, maskIndex: 3) { encoder in
                encoder.setComputePipelineState(pipeline)
                encoder.dispatchThreads(MTLSize(width: width, height: width, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            }
            #expect(!result.isReady)
            #expect(result.encodedField(opticalScale: 2) == nil)
            if commit {
                command.commit()
                command.waitUntilCompleted()
                #expect(command.status == .completed && result.isReady)
            }
            return (result, parameters)
        }
    }

    @Test func signalAndAlignment() throws {
        let f = try Fixture()
        for density in [FieldPool.MaskScale.single, .double] {
            let (result, _) = try f.submit(density, commit: true)
            #expect(result.encodedField(opticalScale: .nan) == nil)
            let field = try #require(result.encodedField(opticalScale: 2))
            #expect(field.layout.mapFormat == .bgra8 && field.layout.maskFormat == .r8)
            #expect(field.layout.mapWidth == 17 && field.layout.maskWidth == 17 * density.rawValue)
            #expect(field.layout.mapBytesPerRow % f.device.minimumLinearTextureAlignment(for: .bgra8Unorm) == 0)
            #expect(field.layout.maskBytesPerRow % f.device.minimumLinearTextureAlignment(for: .r8Unorm) == 0)
            let bytes = try #require(field.aperture.dataProvider?.data) as Data
            let layout = field.layout
            for row in 0..<layout.maskWidth {
                let start = row * layout.maskBytesPerRow
                #expect(bytes[start..<(start + layout.maskWidth)].allSatisfy { $0 == 255 })
            }
        }
    }

    @Test func maskAndMapIndependentlyHoldStorage() throws {
        for keepMap in [true, false] {
            let f = try Fixture()
            var held: AnyObject?
            let original = try autoreleasepool {
                let (result, parameters) = try f.submit(.double, commit: true)
                let field = try #require(result.encodedField(opticalScale: 1))
                if keepMap { held = field.map } else { held = field.aperture }
                return parameters
            }
            let (other, different) = try f.submit(.double, commit: true)
            #expect(original !== different)
            withExtendedLifetime(held) {}
            held = nil
            let (later, reused) = try f.submit(.double, commit: true)
            #expect(original === reused)
            withExtendedLifetime((other, later)) {}
        }
    }

    @Test func abandonedCommandsAndInvalidBindings() throws {
        let f = try Fixture()
        let old = try autoreleasepool { try f.submit(.single, commit: false).1 }
        let (_, fresh) = try f.submit(.single, commit: true)
        #expect(old !== fresh)
        for indices in [(1,1),(-1,1),(0,128)] {
            let buffer = try f.pool.reserve()
            let command = try #require(f.queue.makeCommandBuffer())
            do {
                _ = try buffer.encode(into: command, mapIndex: indices.0, maskIndex: indices.1) { _ in
                    Issue.record("Invalid binding reached the encoding scope")
                }
                Issue.record("Invalid texture indices accepted")
            } catch RefractionError.invalidParameter {}
        }
    }

    @Test func blockedSignalCannotBePublishedOrReused() throws {
        let f = try Fixture()
        let gate = try #require(f.device.makeSharedEvent())
        let command = try #require(f.queue.makeCommandBuffer())
        command.encodeWaitForEvent(gate, value: 1)
        let buffer = try f.pool.reserve()
        guard let original = buffer.parameters else { throw RefractionError.allocation }
        let output = try buffer.encode(into: command, mapIndex: 1, maskIndex: 3) { encoder in
            encoder.setComputePipelineState(f.pipeline)
            encoder.dispatchThreads(MTLSize(width: f.pool.side, height: f.pool.side, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 4, height: 4, depth: 1))
        }
        command.commit()
        do {
            defer { gate.signaledValue = 1 }
            #expect(!output.isReady && output.encodedField(opticalScale: 1) == nil)
            let other = try f.pool.reserve()
            guard let fresh = other.parameters else { throw RefractionError.allocation }
            #expect(fresh !== original)
        }
        command.waitUntilCompleted()
        #expect(command.status == .completed && output.isReady)
        #expect(output.encodedField(opticalScale: 1) != nil)
    }

    @Test func commandCompletionAndWriteSignalHaveDistinctBoundaries() throws {
        let f = try Fixture()
        for policy: FieldPool.Readiness in [.commandCompletion, .fieldSignal] {
            let command = try #require(f.queue.makeCommandBuffer())
            let beyond = try #require(f.device.makeSharedEvent())
            let release = try #require(f.device.makeSharedEvent())
            let reservation = try f.pool.reserve(readiness: policy)
            let output = try reservation.encode(into: command, mapIndex: 1, maskIndex: 3) { encoder in
                encoder.setComputePipelineState(f.pipeline)
                let edge = f.pool.side
                encoder.dispatchThreads(MTLSize(width: edge, height: edge, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            }
            command.encodeSignalEvent(beyond, value: 1)
            command.encodeWaitForEvent(release, value: 1)
            command.commit()
            do {
                defer { release.signaledValue = 1 }
                let deadline = ContinuousClock.now + .milliseconds(300)
                while beyond.signaledValue < 1 && ContinuousClock.now < deadline {
                    Thread.sleep(forTimeInterval: 0.001)
                }
                try #require(beyond.signaledValue == 1)
                #expect(command.status != .completed)
                let early = policy == .fieldSignal
                #expect(output.isReady == early)
                #expect((output.encodedField(opticalScale: 1) != nil) == early)
            }
            command.waitUntilCompleted()
            #expect(command.status == .completed && output.isReady)
            #expect(output.encodedField(opticalScale: 1) != nil)
        }
    }

    @Test func thrownClosureAndUnretainedCommands() throws {
        let f = try Fixture()
        enum Abort: Error { case interrupted }
        let cancelled = try f.pool.reserve()
        guard let original = cancelled.parameters else { throw RefractionError.allocation }
        let abandoned = try #require(f.queue.makeCommandBuffer())
        do {
            _ = try cancelled.encode(into: abandoned, mapIndex: 1, maskIndex: 3) { _ in
                throw Abort.interrupted
            }
            Issue.record("The encoding error did not propagate")
        } catch Abort.interrupted {}
        let descriptor = MTLCommandBufferDescriptor()
        descriptor.retainedReferences = false
        let command = try #require(f.queue.makeCommandBuffer(descriptor: descriptor))
        let next = try f.pool.reserve()
        guard let other = next.parameters else { throw RefractionError.allocation }
        #expect(original !== other)
        do {
            _ = try next.encode(into: command, mapIndex: 1, maskIndex: 3) { _ in
                Issue.record("Command must retain resources")
            }
            Issue.record("Unretained command accepted")
        } catch RefractionError.invalidParameter {}
    }

    @Test func liveResultsAndIndependentSpareLimits() throws {
        let fixture = try Fixture(side: 31)
        var held = [FieldOutput]()
        var originals = [FieldPool.MaskScale: Set<ObjectIdentifier>]()
        var owners = [MTLBuffer]()
        // Retain the parameter objects to prevent identity reuse even if an
        // abandoned reservation was correctly freed by the pool.
        for _ in 0..<6 {
            for scale in [FieldPool.MaskScale.single, .double] {
                let (output, parameters) = try fixture.submit(scale, commit: true)
                let identity = ObjectIdentifier(parameters)
                #expect(!owners.contains { $0 === parameters })
                owners.append(parameters)
                held.append(output)
                originals[scale, default: []].insert(identity)
            }
        }
        autoreleasepool { held.removeAll() }
        for scale in [FieldPool.MaskScale.single, .double] {
            var reused = 0
            for _ in 0..<5 {
                let (output, parameters) = try fixture.submit(scale, commit: true)
                if originals[scale, default: []].contains(ObjectIdentifier(parameters)) { reused += 1 }
                held.append(output)
            }
            #expect(reused == (scale == .single ? 2 : 1))
        }
        withExtendedLifetime((owners, held)) {}
    }

    @Test func anEarlierCompletionCanReadASuccessfulResult() throws {
        let f = try Fixture()
        let command = try #require(f.queue.makeCommandBuffer())
        let output = OSAllocatedUnfairLock<FieldOutput?>(initialState: nil)
        let result = OSAllocatedUnfairLock(initialState: false)
        // The host already has a completion handler when it encodes the field.
        command.addCompletedHandler { completed in
            let handle = output.withLock { $0 }
            let ready = completed.status == .completed && handle?.isReady == true
                && handle?.encodedField(opticalScale: 1) != nil
            result.withLock { $0 = ready }
        }
        let reservation = try f.pool.reserve()
        let field = try reservation.encode(into: command, mapIndex: 1, maskIndex: 3) { encoder in
            encoder.setComputePipelineState(f.pipeline)
            encoder.dispatchThreads(MTLSize(width: 17, height: 17, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        output.withLock { $0 = field }
        #expect(!field.isReady)
        command.commit()
        command.waitUntilCompleted()
        let permitted = result.withLock { $0 }
        #expect(permitted)
        #expect(field.isReady)
    }

    @Test func earlyReleaseIsRecycledOnlyAfterCompletion() throws {
        let f = try Fixture()
        let gate = try #require(f.device.makeSharedEvent())
        for mode in [FieldPool.MaskScale.single, .double] {
            for _ in 0..<16 {
                let next = gate.signaledValue + 1
                let command = try #require(f.queue.makeCommandBuffer())
                let marker: MTLBuffer = try autoreleasepool {
                    command.encodeWaitForEvent(gate, value: next)
                    let reservation = try f.pool.reserve(maskScale: mode)
                    guard let buffer = reservation.parameters else { throw RefractionError.allocation }
                    let output = try reservation.encode(into: command, mapIndex: 1, maskIndex: 3) { encoder in
                        encoder.setComputePipelineState(f.pipeline)
                        let side = f.pool.side * mode.rawValue
                        encoder.dispatchThreads(MTLSize(width: side, height: side, depth: 1),
                                                threadsPerThreadgroup: MTLSize(width: 4, height: 4, depth: 1))
                    }
                    command.commit()
                    #expect(!output.isReady)
                    return buffer
                }
                do {
                    defer { gate.signaledValue = next }
                    let other = try f.pool.reserve(maskScale: mode)
                    guard let fresh = other.parameters else { throw RefractionError.allocation }
                    #expect(marker !== fresh)
                }
                command.waitUntilCompleted()
                try #require(command.status == .completed)
                try autoreleasepool {
                    let (handle, after) = try f.submit(mode, commit: true)
                    #expect(marker === after)
                    #expect(handle.isReady)
                }
            }
        }
    }

    @Test func aDelayedConsumerCanOutliveItsPool() throws {
        weak var pool: FieldPool?
        let delayed: EncodedField = try autoreleasepool {
            let f = try Fixture(side: 33)
            pool = f.pool
            let (handle, _) = try f.submit(.double, commit: true)
            return try #require(handle.encodedField(opticalScale: 2))
        }
        #expect(pool == nil)
        // Render only after the pool and output are gone. Each provider
        // must remain usable without a live command buffer or host.
        let image = delayed.map.cropped(to: CGRect(x: 4, y: 4, width: 24, height: 24))
        let color = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var row = [UInt8](repeating: 0, count: 24 * 4)
        let context = CIContext(options: [.cacheIntermediates: false])
        row.withUnsafeMutableBytes { bytes in
            context.render(image, toBitmap: bytes.baseAddress!, rowBytes: bytes.count,
                           bounds: CGRect(x: 4, y: 6, width: 24, height: 1), format: .RGBA8, colorSpace: color)
        }
        #expect(row[0] > 15 && row[0] < 45)
        #expect(row[92] > 192 && row[92] < 224)
        let mask = try #require(delayed.aperture.dataProvider?.data) as Data
        #expect(mask[0] == 255)
        #expect(mask[65 * delayed.layout.maskBytesPerRow + 65] == 255)
    }

    @Test func simultaneousReadersCannotReturnTheSameStorageTwice() throws {
        let f = try Fixture(side: 33)
        for _ in 0..<8 {
            let marker: MTLBuffer = try autoreleasepool {
                let (handle, owner) = try f.submit(.single, commit: true)
                DispatchQueue.concurrentPerform(iterations: 32) { _ in
                    autoreleasepool {
                        let field = handle.encodedField(opticalScale: 1)
                        #expect(field?.layout.mapWidth == 33)
                        #expect(field?.aperture.width == 33)
                    }
                }
                return owner
            }
            let a = try f.pool.reserve()
            let b = try f.pool.reserve()
            guard let first = a.parameters, let second = b.parameters else { throw RefractionError.allocation }
            #expect(marker === first)
            #expect(first !== second)
        }
    }

}
