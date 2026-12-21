import AppKit
import CoreImage
import QuartzCore

/// An AppKit-owned carrier keeps the material small. Its content moves
/// inside the same fixed panel, without layout or window movement.
@MainActor
private final class GlassPlacement: NSView {
    private var origin = CGPoint.zero
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
    override var isOpaque: Bool { false }

    override func updateLayer() {
        layer?.sublayerTransform = CATransform3DMakeTranslation(origin.x, origin.y, 0)
    }

    func place(at point: CGPoint) {
        if point == origin { return }
        origin = point
        needsDisplay = true
        displayIfNeeded()
    }
}

/// The material changes once per accepted sample. Keep four invariant
/// color and sharpness filters on a separate layer inside the aperture.
/// The writer only sees the aperture's dedicated child layer.
@MainActor
private final class GlassFinish: NSView {
    let aperture = CALayer()
    override var wantsUpdateLayer: Bool { true }
    override var isOpaque: Bool { false }
    override func updateLayer() {
        if layer?.mask !== aperture { layer?.mask = aperture }
    }
}

/// A glass substrate behind a transparent sibling. The host owns the
/// window, foreground and transaction. All structural changes run on main.
@MainActor
public final class RefractionSurface {
    public let spec: SurfaceSpec
    public let verified: Bool
    public let writer: SurfaceWriter

    private let base: NSView
    private let distortion = CALayer()
    private let finish: GlassFinish
    private let carrier: GlassPlacement
    private let sharpness: Double
    private let samplingCorrection: Double

    /// Insert in an existing, transparent, unflipped, layer-backed sRGB host.
    /// A separate layer-hosting view can serve as the front sibling.
    public static func attach(to parent: NSView, below front: NSView, spec: SurfaceSpec,
                              policy: Availability.Policy = .verifiedOnly) throws -> RefractionSurface {
        let environment = Availability.inspect(parent: parent, front: front, spec: spec)
        switch Availability.evaluate(environment, policy: policy) {
        case .unavailable(let reason):
            throw RefractionError.disabled(reason)
        case .available(let verified):
            return try RefractionSurface(spec: spec, verified: verified, parent: parent, front: front)
        }
    }

    private init(spec: SurfaceSpec, verified: Bool, parent: NSView, front: NSView) throws {
        self.spec = spec
        self.verified = verified
        let side = Double(spec.side)
        let backing = Double(spec.backingScale)
        // Apply the short-edge correction once, independently of map encoding.
        // Only the 80 pt, 1× compatibility configuration applies the
        // 1.09 displacement correction. See Docs/Measurements.md.
        samplingCorrection = backing == 1 && side == 80 ? 1.09 : 1
        sharpness = backing == 1 ? 1.91 : 1.06
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        carrier = GlassPlacement(frame: rect)
        carrier.wantsLayer = true
        carrier.layerContentsRedrawPolicy = .onSetNeedsDisplay
        carrier.clipsToBounds = false
        finish = GlassFinish(frame: rect)
        base = NSView(frame: rect)
        base.wantsLayer = true
        base.layerContentsRedrawPolicy = .onSetNeedsDisplay
        guard base.layer != nil else { throw RefractionError.allocation }
        let mask = finish.aperture
        mask.frame = base.bounds
        let gate = CALayer()
        writer = SurfaceWriter(surface: distortion, aperture: gate, side: spec.side,
                               correction: samplingCorrection, keepAperture: true)
        gate.actions = ["opacity": NSNull(), "position": NSNull(), "bounds": NSNull(),
                        "contents": NSNull(), "transform": NSNull()]
        gate.opacity = 0
        gate.frame = mask.bounds
        gate.contentsScale = 2
        gate.contentsGravity = .resize
        gate.minificationFilter = .linear
        gate.magnificationFilter = .linear
        mask.addSublayer(gate)
        finish.wantsLayer = true
        finish.layerContentsRedrawPolicy = .onSetNeedsDisplay
        try installSubstrate(calibrated: verified)
        finish.addSubview(base)
        carrier.setAccessibilityElement(false)
        carrier.setAccessibilityChildren([])
        carrier.addSubview(finish)
        parent.addSubview(carrier, positioned: .below, relativeTo: front)
        var attached = false
        defer { if !attached { carrier.removeFromSuperview() } }
        // This view hosts only our own layer. Its background is the
        // system glass inside the same masked subtree, never the foreground.
        let host = NSView(frame: base.bounds)
        distortion.frame = host.bounds
        distortion.contentsScale = backing
        distortion.actions = ["filters": NSNull(), "backgroundFilters": NSNull()]
        host.layer = distortion
        host.wantsLayer = true
        base.addSubview(host)
        guard host.layer === distortion else { throw RefractionError.filter }
        finish.needsDisplay = true
        finish.displayIfNeeded()
        guard finish.layer?.mask === mask else { throw RefractionError.filter }
        attached = true
    }

    /// Close the aperture and remove the carrier after the last writer has returned.
    public func detach() {
        guard writer.active else { return }
        writer.invalidate()
        carrier.removeFromSuperview()
    }

    /// Require an absolute placement after the host changes hands.
    /// Cancel an unshown placement. A visible exposure remains until
    /// its owner retires it, places another field or detaches the surface.
    public func requirePlacement() { writer.requirePlacement() }

    /// Position a closed, prewarmed carrier before its first dynamic field arrives.
    ///
    /// Call after `warm(_:)` with a reusable field. The aperture remains closed.
    /// This returns false without moving a pending or visible field. A later
    /// relative placement still checks its optical scale and translation bounds.
    /// Serialize this call with every access to the writer.
    public func prepareTranslation(at origin: CGPoint) -> Bool {
        guard writer.positionWarmMap(at: origin) else { return false }
        carrier.place(at: origin)
        return true
    }

    private func checkedScale(for field: EncodedField, at origin: CGPoint) throws -> Double {
        guard writer.active else { throw RefractionError.detached }
        guard field.side == spec.side else { throw RefractionError.unsupportedLayout }
        let scale = samplingCorrection * field.opticalScale
        guard origin.x.isFinite, origin.y.isFinite, scale.isFinite, scale > 0 else {
            throw RefractionError.invalidParameter("placement")
        }
        return scale
    }

    /// Install the static filter stack with the aperture closed.
    /// Warming an active surface retires its current exposure. A size
    /// or optical scale rejected at preflight leaves the exposure intact.
    public func warm(_ field: EncodedField) throws {
        _ = try checkedScale(for: field, at: .zero)
        writer.close()
        _ = try place(field, at: .zero)
        // Retain reusable static maps for the first placement. A dynamic map
        // may lease a pool reservation and must not pin it during warm-up.
        if field.reusable { writer.requirePlacement(keepingWarmMap: true) }
        else { writer.close() }
    }

    private func installSubstrate(calibrated: Bool) throws {
        #if compiler(>=6.2) && !REFRACTKIT_NO_NATIVE_GLASS
        if #available(macOS 26.0, *) {
            let content = NSGlassEffectView(frame: base.bounds)
            // The color matrix was measured with the dark material. Match
            // that substrate without restyling the host or its foreground.
            if calibrated { content.appearance = NSAppearance(named: .darkAqua) }
            content.style = .clear
            content.cornerRadius = 0
            // Only the material coordinate system changes. The camera,
            // the aperture and the foreground keep their original scale.
            content.bounds.size = CGSize(width: base.bounds.width * 40, height: base.bounds.height * 40)
            base.addSubview(content)
            return
        }
        #endif
        throw RefractionError.disabled(.noProvider)
    }

    private func filters(_ map: CIImage, scale: Double) throws -> [CIFilter] {
        func make(_ name: String, _ values: [String: Any] = [:]) throws -> CIFilter {
            guard let f = CIFilter(name: name, parameters: values) else { throw RefractionError.filter }
            return f
        }
        return try [
            make("CIGlassDistortion", ["inputTexture": map, kCIInputScaleKey: scale,
                                       kCIInputCenterKey: CIVector(x: 1, y: 1)]),
            make("CILinearToSRGBToneCurve"),
            make("CIColorMatrix", [
                "inputRVector": CIVector(x: 1.111, y: 0.269, z: 0.018, w: 0),
                "inputGVector": CIVector(x: 0.070, y: 1.312, z: 0.016, w: 0),
                "inputBVector": CIVector(x: 0.077, y: 0.265, z: 1.056, w: 0),
                "inputBiasVector": CIVector(x: -0.132, y: -0.132, z: -0.132, w: 0)
            ]),
            make("CIUnsharpMask", [kCIInputRadiusKey: 1.2, kCIInputIntensityKey: sharpness]),
            make("CISRGBToneCurveToLinear")
        ]
    }

    /// Place the field at an absolute origin in parent points. The returned
    /// handle controls its aperture in the caller's current transaction.
    public func place(_ field: EncodedField, at origin: CGPoint) throws -> Exposure {
        let scale = try checkedScale(for: field, at: origin)
        let installedScale = writer.installedScale
        if !field.reusable || writer.previousMap !== field.map || writer.translated || installedScale != scale {
            if let installedScale {
                distortion.setValue(field.map, forKeyPath: "backgroundFilters.refraction.inputTexture")
                if installedScale != scale {
                    distortion.setValue(scale, forKeyPath: "backgroundFilters.refraction.inputScale")
                }
            } else {
                let stack = try filters(field.map, scale: scale)
                stack[0].name = "refraction"
                distortion.backgroundFilters = [stack[0]]
                finish.contentFilters = Array(stack.dropFirst())
                guard let first = distortion.backgroundFilters?.first as? CIFilter, first.name == "refraction"
                else { throw RefractionError.filter }
            }
        }
        carrier.place(at: origin)
        return writer.placed(field, at: origin)
    }
}
