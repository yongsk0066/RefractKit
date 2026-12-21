import CoreImage
import Metal
import os
import RefractKit

/// A fixed point size on a single device. The pool can hold two ordinary
/// buffers and one buffer with a double-density aperture. Additional live
/// clients may allocate more. A reservation never waits for another client.
public final class FieldPool: Sendable {
    public enum MaskScale: Int, Sendable {
        case single = 1, double = 2
    }

    /// Determines when consumers may create a pair of images.
    public enum Readiness: Sendable {
        /// Require both the field signal and a successful command completion.
        case commandCompletion
        /// Require just the field signal. Use only for a host that already
        /// coordinates GPU progress and owns command fault handling.
        case fieldSignal
    }

    public let side: Int
    public let parameterBytes: Int
    private let device: MTLDevice
    private let color: CGColorSpace
    private let cache = FieldCache()

    /// Request optional shared parameter storage for commands prepared before
    /// their input is known. A zero size omits the parameter buffer.
    public init(device: MTLDevice, side: Int, parameterBytes: Int = 0) throws {
        _ = try checkedArea(side)
        guard device.hasUnifiedMemory, (0...device.maxBufferLength).contains(parameterBytes),
              let color = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw RefractionError.unsupportedLayout
        }
        self.device = device
        self.side = side
        self.parameterBytes = parameterBytes
        self.color = color
    }

    /// Reserve storage for one complete write. Cached storage has unspecified
    /// contents. Initialize all parameters that your shader reads.
    public func reserve(maskScale: MaskScale = .single,
                        readiness: Readiness = .commandCompletion) throws -> FieldBuffer {
        let entry = try cache.acquire(device: device, edge: side, doubled: maskScale == .double,
                                      parameterBytes: parameterBytes)
        return try FieldBuffer(output: FieldOutput(entry: entry, color: color, cache: cache, readiness: readiness))
    }
}

/// A single-use reservation. Encode all writes in the provided scope.
/// The caller owns the command buffer and commits it exactly once.
public struct FieldBuffer: ~Copyable {
    private let output: FieldOutput
    fileprivate init(output: FieldOutput) { self.output = output }

    /// Optional input buffer. Retain it only for this reservation, finish
    /// writing before commit and never modify it while the GPU is using it.
    public var parameters: MTLBuffer? { output.backing.inputs }

    /// Binds square BGRA8 and R8 output textures, runs the caller's kernels,
    /// ends encoding and appends one readiness signal on the same command.
    /// Leave the bindings intact, write every sample and let this method end
    /// the encoder. Pass a fresh, unenqueued command with retained references.
    /// If the closure throws, abandon the command. Never use the two output
    /// textures or the parameter buffer in later encoders. In field-signal
    /// mode the pool can reuse them once the event fires and all leases end.
    public consuming func encode(into command: MTLCommandBuffer, mapIndex: Int, maskIndex: Int,
                                 _ body: (MTLComputeCommandEncoder) throws -> Void) throws -> FieldOutput {
        let storage = output.backing
        guard mapIndex != maskIndex, (0..<128).contains(mapIndex), (0..<128).contains(maskIndex),
              command.device.registryID == storage.field.device.registryID,
              command.status == .notEnqueued, command.retainedReferences else {
            throw RefractionError.invalidParameter("command or texture indices")
        }
        guard let encoder = command.makeComputeCommandEncoder() else { throw RefractionError.allocation }
        encoder.setTexture(storage.height, index: mapIndex)
        encoder.setTexture(storage.opacity, index: maskIndex)
        do {
            defer { encoder.endEncoding() }
            try body(encoder)
        }
        command.encodeSignalEvent(storage.done, value: output.value)
        output.completion?.observe(command)
        return output
    }
}

// The reservation owns all writes. The cache touches an entry only after
// the event has signaled and both providers have released their leases.
private final class FieldStorage: @unchecked Sendable {
    let height, opacity: MTLTexture
    let field, mask: MTLBuffer
    let inputs: MTLBuffer?
    let rowBytes, maskRowBytes: Int
    let doubled: Bool
    let done: MTLSharedEvent

    init(device: MTLDevice, edge: Int, doubled: Bool, parameterBytes: Int) throws {
        let align = max(1, device.minimumLinearTextureAlignment(for: .bgra8Unorm))
        rowBytes = (4 * edge + align - 1) / align * align
        let width = doubled ? edge * 2 : edge
        let maskAlign = max(1, device.minimumLinearTextureAlignment(for: .r8Unorm))
        maskRowBytes = (width + maskAlign - 1) / maskAlign * maskAlign
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: edge, height: edge, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderWrite, .shaderRead]
        let expanded = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: width, mipmapped: false)
        expanded.storageMode = .shared
        expanded.usage = [.shaderWrite, .shaderRead]
        if parameterBytes > 0 {
            guard let parameters = device.makeBuffer(length: parameterBytes, options: .storageModeShared)
            else { throw RefractionError.allocation }
            inputs = parameters
        } else {
            inputs = nil
        }
        guard let done = device.makeSharedEvent(),
              let field = device.makeBuffer(length: rowBytes * edge, options: .storageModeShared),
              let mask = device.makeBuffer(length: maskRowBytes * width, options: .storageModeShared),
              let h = field.makeTexture(descriptor: desc, offset: 0, bytesPerRow: rowBytes),
              let a = mask.makeTexture(descriptor: expanded, offset: 0, bytesPerRow: maskRowBytes)
        else { throw RefractionError.allocation }
        self.doubled = doubled
        self.done = done
        self.field = field
        self.mask = mask
        height = h
        opacity = a
    }
}

/// Keep up to two spare maps for consecutive poses and one with the
/// larger mask. Commands and data providers are single use.
private final class FieldCache: Sendable {
    struct Entry: Sendable {
        let backing: FieldStorage
        let value: UInt64
    }

    private struct Idle {
        var recent: Entry?
        var previous: Entry?
        var expanded: Entry?

        mutating func take(doubled: Bool) -> Entry? {
            if doubled {
                defer { expanded = nil }
                return expanded
            }
            let result = recent
            recent = previous
            previous = nil
            return result
        }

        mutating func park(_ next: Entry) {
            // No Metal property lookups while holding the idle lock.
            if !next.backing.doubled {
                guard previous == nil else { return }
                previous = recent
                recent = next
            } else if expanded == nil {
                expanded = next
            }
        }
    }
    private let idle = OSAllocatedUnfairLock(initialState: Idle())

    func acquire(device: MTLDevice, edge: Int, doubled: Bool, parameterBytes: Int) throws -> Entry {
        let entry = idle.withLock { $0.take(doubled: doubled) }
        if let entry { return entry }
        return Entry(backing: try FieldStorage(device: device, edge: edge, doubled: doubled, parameterBytes: parameterBytes), value: 1)
    }

    func recycle(_ entry: Entry) {
        let pair = entry.backing
        // A signal-only host can retire an unsubmitted reservation. Test
        // the exact generation even after a successful strict completion.
        guard entry.value < UInt64.max, pair.done.signaledValue == entry.value else { return }
        let next = Entry(backing: pair, value: entry.value + 1)
        idle.withLock { $0.park(next) }
    }
}

// A delayed callback may keep this one reservation alive, never the pool
// or the other idle buffers. The value is immutable once it leaves the pool.
private struct ReturnTicket: Sendable {
    let entry: FieldCache.Entry
    weak var cache: FieldCache?

    func recycle() { cache?.recycle(entry) }
}

// Success and the last image release can arrive in either order. Only the
// second event can return storage. A failed or abandoned command has no
// route to the idle cache. Do not call the driver or the cache under lock.
private final class CompletionReceipt: Sendable {
    private struct State {
        weak var command: MTLCommandBuffer?
        var success: Bool?
        var pending: ReturnTicket?
    }
    // The weak MTLCommandBuffer is not Sendable. Only this lock can
    // load it. No caller gets the command, and status is read outside
    // the critical section so a driver callback can always enter.
    private let completed = OSAllocatedUnfairLock(uncheckedState: State())

    func observe(_ command: MTLCommandBuffer) {
        completed.withLockUnchecked { $0.command = command }
        command.addCompletedHandler { [completed] buffer in
            let success = buffer.status == .completed
            let late = completed.withLockUnchecked { state -> ReturnTicket? in
                state.success = success
                defer { state.pending = nil }
                return state.pending
            }
            if success { late?.recycle() }
        }
    }

    func retire(_ ticket: ReturnTicket) {
        let ready = completed.withLockUnchecked { state in
            if let success = state.success { return success }
            state.pending = ticket
            return false
        }
        if ready { ticket.recycle() }
    }

    var succeeded: Bool {
        // A host completion can run first. Consult the live status until
        // our callback records the result, even in that narrow interval.
        let (command, success) = completed.withLockUnchecked { ($0.command, $0.success) }
        return success ?? (command?.status == .completed)
    }
}

/// The image and each provider retain this token independently.
/// Core Graphics may read either data source after a frame retires.
private final class FieldLease: Sendable {
    private let ticket: ReturnTicket
    var entry: FieldCache.Entry { ticket.entry }
    let completion: CompletionReceipt?

    init(_ entry: FieldCache.Entry, cache: FieldCache, readiness: FieldPool.Readiness) {
        ticket = ReturnTicket(entry: entry, cache: cache)
        completion = readiness == .commandCompletion ? CompletionReceipt() : nil
    }

    deinit {
        if let completion { completion.retire(ticket) }
        else { ticket.recycle() }
    }
}

/// A sealed pair. No public operation permits a second write or changes the
/// readiness event. Images retain the storage even after this handle dies.
/// Provider handles stay private. Each wraps a fixed address and exposes
/// bytes only after the shared event signals. The lease excludes writers.
public final class FieldOutput: Sendable {
    // CGDataProvider has no Sendable annotation. Each immutable pair
    // remains private and only backs read-only images from one lease.
    private struct Providers: @unchecked Sendable {
        let height, mask: CGDataProvider
    }

    private let providers: Providers
    private let lease: FieldLease
    fileprivate var backing: FieldStorage { lease.entry.backing }
    fileprivate var value: UInt64 { lease.entry.value }
    private let color: CGColorSpace

    fileprivate var completion: CompletionReceipt? { lease.completion }

    /// False before the paired signal. By default, the command must also
    /// finish successfully. Check again on your next update if needed.
    public var isReady: Bool {
        guard backing.done.signaledValue == value else { return false }
        return completion?.succeeded ?? true
    }

    fileprivate init(entry: FieldCache.Entry, color: CGColorSpace, cache: FieldCache,
                     readiness: FieldPool.Readiness) throws {
        let token = FieldLease(entry, cache: cache, readiness: readiness)
        self.color = color
        self.lease = token
        providers = try Providers(height: Self.retain(entry.backing.field, token: token),
                                  mask: Self.retain(entry.backing.mask, token: token))
    }

    private static func retain(_ buffer: MTLBuffer, token: FieldLease) throws -> CGDataProvider {
        let owner = Unmanaged.passRetained(token)
        guard let bridge = CGDataProvider(dataInfo: owner.toOpaque(), data: buffer.contents(),
                                          size: buffer.length, releaseData: { info, _, _ in
            if let info { Unmanaged<FieldLease>.fromOpaque(info).release() }
        }) else {
            owner.release()
            throw RefractionError.allocation
        }
        return bridge
    }

    /// Returns nil until ready, for an invalid gain or on image failure.
    /// This call neither waits for the command nor copies either raster.
    public func encodedField(opticalScale: Double) -> EncodedField? {
        guard opticalScale.isFinite, opticalScale > 0, isReady else { return nil }
        let storage = backing
        let width = storage.height.width
        let maskWidth = storage.opacity.width
        let options = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let raster = CGImage(width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: storage.rowBytes, space: color, bitmapInfo: CGBitmapInfo(rawValue: options),
            provider: providers.height, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let mask = EncodedField.coverage(width: maskWidth, rowBytes: storage.maskRowBytes,
                                               provider: providers.mask) else { return nil }
        let layout = FieldLayout(mapWidth: width, mapBytesPerRow: storage.rowBytes, mapFormat: .bgra8,
                                 maskWidth: maskWidth, maskBytesPerRow: storage.maskRowBytes, maskFormat: .r8)
        return EncodedField(side: width, opticalScale: opticalScale, layout: layout,
                            map: CIImage(cgImage: raster), aperture: mask)
    }
}
