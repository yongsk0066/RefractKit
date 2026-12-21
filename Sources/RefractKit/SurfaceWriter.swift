import CoreImage
import QuartzCore

/// An absolute host-time boundary between two opacity values.
public struct ExposureStep: Sendable {
    public let before, after: Float
    public let switchAt, interval: CFTimeInterval

    public init?(before: Float, after: Float, switchAt: CFTimeInterval, interval: CFTimeInterval) {
        guard (0...1).contains(before), (0...1).contains(after),
              interval > 0, (interval * 2).isFinite,
              (switchAt - interval).isFinite, (switchAt + interval).isFinite else { return nil }
        self.before = before
        self.after = after
        self.switchAt = switchAt
        self.interval = interval
    }
}

/// A single placement on a particular surface. Use it in the same transaction
/// as the foreground. Older handles cannot replace or hide a newer exposure.
public struct Exposure {
    fileprivate let writer: SurfaceWriter
    fileprivate let serial: UInt64
    fileprivate let center: CGPoint

    @discardableResult
    public func show(opacity: Float) -> Bool {
        writer.show(self, opacity: opacity, step: nil)
    }

    @discardableResult
    public func show(_ step: ExposureStep) -> Bool {
        writer.show(self, opacity: step.after, step: step)
    }

    public func retire() { writer.retire(serial) }
}

/// A single-owner interface to two dedicated Core Animation layers.
/// Use the main actor for this writer and every exposure. A serial queue
/// does not make AppKit work safe. Finish placement and retirement before
/// detaching the surface. Neither handle is Sendable.
public final class SurfaceWriter {
    private static let animation = "refractionPair"
    // Preserve mask membership across a missed publication. A shared
    // transparent pixel cannot retain either of the previous field providers.
    // If it cannot be allocated, fall back to the unmounted aperture.
    static let transparentPixel: CGImage? = {
        let bytes = Data(repeating: 0, count: 4)
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    private let surface, gate: CALayer
    private let emptyMask: CGImage?
    private let side: Int
    private let correction: Double
    private var anchor: CGPoint?
    // The relative path and the host must agree on the filter's gain.
    // Retiring a field clears its image, leaving the installed filter intact.
    private(set) var installedScale: Double?
    private var offset = CGPoint.zero
    private var placement: UInt64 = 0
    private var displayed: UInt64?
    private var currentMask: CGImage?
    private var hasStep = false
    private var holdsTexture = false
    private(set) var previousMap: CIImage?
    private(set) var active = true
    private(set) var translated = false

    @MainActor
    init(surface: CALayer, aperture: CALayer, side: Int, correction: Double,
         keepAperture: Bool = false) {
        self.surface = surface
        gate = aperture
        emptyMask = keepAperture ? Self.transparentPixel : nil
        self.side = side
        self.correction = correction
    }

    private func setCenter(_ vector: CGPoint) {
        if vector != offset {
            let center = CIVector(x: 1 + vector.x, y: 1 + vector.y)
            surface.setValue(center, forKeyPath: "backgroundFilters.refraction.inputCenter")
            offset = vector
        }
    }

    @MainActor
    func requirePlacement(keepingWarmMap: Bool = false) {
        anchor = nil
        placement &+= 1
        // An unshown handle can no longer retire this placement.
        // Only explicit warm-up retains the map without a mask.
        if displayed == nil, currentMask != nil {
            if keepingWarmMap && previousMap != nil { currentMask = nil }
            else { releaseField() }
        }
    }

    // A warm-up keeps a reusable texture, but no aperture or live handle.
    // Never move the carrier under a pending or visible exposure.
    @MainActor
    func positionWarmMap(at point: CGPoint) -> Bool {
        guard active, currentMask == nil, displayed == nil, previousMap != nil,
              installedScale != nil, point.x.isFinite, point.y.isFinite else { return false }
        anchor = point
        return true
    }

    @MainActor
    func placed(_ field: EncodedField, at origin: CGPoint) -> Exposure {
        anchor = origin
        installedScale = correction * field.opticalScale
        setCenter(.zero)
        translated = false
        previousMap = field.reusable ? field.map : nil
        return exposure(field.aperture, at: .zero)
    }

    private func removeStep() {
        if hasStep {
            gate.removeAnimation(forKey: Self.animation)
            hasStep = false
        }
    }

    // Map, carrier and mask belong to one transaction. A caller can
    // decline to show the replacement, even after a scheduled swap.
    private func conceal(bridging: Bool = false) {
        removeStep()
        currentMask = nil
        if displayed != nil {
            let blank = bridging ? emptyMask : nil
            gate.contents = blank
            gate.opacity = blank == nil ? 0 : 1
            displayed = nil
        }
    }

    private func exposure(_ mask: CGImage, at delta: CGPoint) -> Exposure {
        conceal()
        holdsTexture = true
        placement &+= 1
        let half = CGFloat(side) * 0.5
        currentMask = mask
        return Exposure(writer: self, serial: placement,
                        center: CGPoint(x: half + delta.x, y: half + delta.y))
    }

    private func translation(to origin: CGPoint, opticalScale: Double) -> CGPoint? {
        guard installedScale == correction * opticalScale else { return nil }
        return boundedDelta(to: origin)
    }

    private func boundedDelta(to origin: CGPoint) -> CGPoint? {
        guard active, let anchor else { return nil }
        let delta = CGPoint(x: origin.x - anchor.x, y: origin.y - anchor.y)
        let margin = 6 * CGFloat(side) / 160
        guard abs(delta.x) <= margin, abs(delta.y) <= margin else { return nil }
        return delta
    }

    /// Preflight a relative update without materializing either raster.
    public func canTranslate(to origin: CGPoint, opticalScale: Double) -> Bool {
        translation(to: origin, opticalScale: opticalScale) != nil
    }

    /// Updates only the object-owned layers. A nil result leaves the current
    /// exposure intact. Place the field again to establish a new anchor.
    public func tryTranslate(_ field: EncodedField, to origin: CGPoint) -> Exposure? {
        guard side == field.side, let delta = translation(to: origin, opticalScale: field.opticalScale) else {
            return nil
        }
        return update(field, by: delta)
    }

    // A single transaction owner can replace the field and its encoding
    // gain together. Check the carrier before creating image providers.
    // Revalidate after the callback before modifying either filter input.
    @_spi(FramePlacement)
    public func tryPlaceRelative(_ makeField: @autoclosure () -> EncodedField?,
                                 at origin: CGPoint) -> Exposure? {
        let serial = placement
        guard boundedDelta(to: origin) != nil, let field = makeField(),
              placement == serial, side == field.side, let previous = installedScale,
              let delta = boundedDelta(to: origin) else { return nil }
        let scale = correction * field.opticalScale
        guard scale.isFinite, scale > 0 else { return nil }
        if scale != previous {
            surface.setValue(scale, forKeyPath: "backgroundFilters.refraction.inputScale")
            installedScale = scale
        }
        return update(field, by: delta)
    }

    private func update(_ field: EncodedField, by delta: CGPoint) -> Exposure {
        surface.setValue(field.map, forKeyPath: "backgroundFilters.refraction.inputTexture")
        setCenter(delta)
        translated = true
        previousMap = nil
        return exposure(field.aperture, at: delta)
    }

    fileprivate func show(_ handle: Exposure, opacity: Float, step: ExposureStep?) -> Bool {
        guard active, placement == handle.serial, let currentMask,
              (0...1).contains(opacity) else { return false }
        removeStep()
        if gate.position != handle.center { gate.position = handle.center }
        gate.contents = currentMask
        gate.opacity = opacity
        displayed = handle.serial
        if let step {
            let swap = CAKeyframeAnimation(keyPath: "opacity")
            swap.calculationMode = .discrete
            swap.values = [step.before, step.after]
            swap.keyTimes = [0, 0.5, 1]
            swap.duration = 2 * step.interval
            swap.beginTime = gate.convertTime(step.switchAt - step.interval, from: nil)
            swap.fillMode = .backwards
            swap.timingFunction = CAMediaTimingFunction(name: .linear)
            gate.add(swap, forKey: Self.animation)
            hasStep = true
        }
        return true
    }

    // Dropping a mask alone leaves the height provider reachable via the
    // filter. Clear both on retirement, but keep the filter stack installed.
    private func releaseField(bridging: Bool = false) {
        conceal(bridging: bridging)
        if holdsTexture {
            surface.setValue(nil, forKeyPath: "backgroundFilters.refraction.inputTexture")
            holdsTexture = false
        }
        previousMap = nil
    }

    fileprivate func retire(_ serial: UInt64) {
        guard active, serial == placement || serial == displayed else { return }
        placement &+= 1
        releaseField(bridging: true)
    }

    @MainActor
    func close() {
        releaseField()
        // A retired aperture may still contain the transparent pixel.
        gate.opacity = 0
        gate.contents = nil
        requirePlacement()
    }

    @MainActor
    func invalidate() {
        close()
        active = false
        surface.backgroundFilters = nil
    }
}
