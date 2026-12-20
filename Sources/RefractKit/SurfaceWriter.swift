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
/// Use the main actor for ordinary clients. This type is intentionally
/// non-Sendable. A host providing its own isolation must serialize every
/// call, including placement and retirement, and drain writes before detach.
public final class SurfaceWriter {
    private static let animation = "refractionPair"
    private let surface, gate: CALayer
    private let side: Int
    private let correction: Double
    private var anchor: CGPoint?
    private var multiplier: Double?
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
    init(surface: CALayer, aperture: CALayer, side: Int, correction: Double) {
        self.surface = surface
        gate = aperture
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
              multiplier != nil, point.x.isFinite, point.y.isFinite else { return false }
        anchor = point
        return true
    }

    @MainActor
    func placed(_ field: EncodedField, at origin: CGPoint) -> Exposure {
        anchor = origin
        multiplier = correction * field.opticalScale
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
    private func conceal() {
        removeStep()
        currentMask = nil
        if displayed != nil {
            gate.opacity = 0
            gate.contents = nil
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
        guard active, let anchor, multiplier == correction * opticalScale else { return nil }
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
    private func releaseField() {
        conceal()
        if holdsTexture {
            surface.setValue(nil, forKeyPath: "backgroundFilters.refraction.inputTexture")
            holdsTexture = false
        }
        previousMap = nil
    }

    fileprivate func retire(_ serial: UInt64) {
        guard active, serial == placement || serial == displayed else { return }
        placement &+= 1
        releaseField()
    }

    @MainActor
    func close() {
        releaseField()
        requirePlacement()
    }

    @MainActor
    func invalidate() {
        close()
        active = false
        surface.backgroundFilters = nil
    }
}
