import AppKit
import Darwin

/// Evaluates a host snapshot without registering observers or changing settings.
public enum Availability {
    public enum Policy: Sendable {
        /// Use only configurations listed in the calibration record.
        case verifiedOnly
        /// Preserve the host material appearance on a supported system.
        /// Compatibility mode never claims the calibrated response.
        case appCompatibility
    }

    public enum Appearance: Sendable { case light, dark }

    public enum Reason: Error, Equatable, Sendable {
        case reduceTransparency, increasedContrast, noProvider, invalidHost
        case profileMismatch, unverifiedConfiguration
    }

    public enum Decision: Equatable, Sendable {
        case available(verified: Bool)
        case unavailable(Reason)
    }

    public struct Configuration: Equatable, Sendable {
        public let systemBuild: String
        public let spec: SurfaceSpec
        public let appearance: Appearance
        public let profileVersion: Int

        public init(systemBuild: String, spec: SurfaceSpec, appearance: Appearance,
                    profileVersion: Int = SurfaceSpec.profileVersion) {
            self.systemBuild = systemBuild
            self.spec = spec
            self.appearance = appearance
            self.profileVersion = profileVersion
        }
    }

    /// Snapshot for preflight and testing. Attachment always checks the actual host.
    public struct Environment: Equatable, Sendable {
        public let configuration: Configuration
        public let reduceTransparency, increasedContrast, providerAvailable, validHost: Bool

        public init(configuration: Configuration, reduceTransparency: Bool, increasedContrast: Bool,
                    providerAvailable: Bool, validHost: Bool) {
            self.configuration = configuration
            self.reduceTransparency = reduceTransparency
            self.increasedContrast = increasedContrast
            self.providerAvailable = providerAvailable
            self.validHost = validHost
        }
    }

    /// Exact configurations that passed the published chart checks.
    public static let verifiedConfigurations = Calibration.configurations

    public static var providerAvailable: Bool {
        #if compiler(>=6.2) && !REFRACTKIT_NO_NATIVE_GLASS
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    public static func evaluate(_ environment: Environment, policy: Policy = .verifiedOnly) -> Decision {
        if environment.reduceTransparency { return .unavailable(.reduceTransparency) }
        if environment.increasedContrast { return .unavailable(.increasedContrast) }
        guard environment.providerAvailable else { return .unavailable(.noProvider) }
        guard environment.validHost else { return .unavailable(.invalidHost) }
        let configuration = environment.configuration
        guard configuration.profileVersion == SurfaceSpec.profileVersion else {
            return .unavailable(.profileMismatch)
        }
        if policy == .appCompatibility { return .available(verified: false) }
        guard verifiedConfigurations.contains(configuration) else {
            return .unavailable(.unverifiedConfiguration)
        }
        return .available(verified: true)
    }

    /// Read settings on the main actor. Call again after a window changes
    /// screens, its appearance changes or accessibility settings change.
    @MainActor
    public static func inspect(parent: NSView, front: NSView, spec: SurfaceSpec) -> Environment {
        let workspace = NSWorkspace.shared
        let window = parent.window
        let appearance: Appearance = parent.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .dark : .light
        let configuration = Configuration(systemBuild: build, spec: spec, appearance: appearance)
        let background: NSColor? = window?.backgroundColor
        // The optical calibration assumes a point in the lens is a point
        // in the window. Check both basis vectors, including ancestor views.
        func aligned(_ matrix: CATransform3D) -> Bool {
            if CATransform3DIsIdentity(matrix) { return true }
            // Undoing an AppKit rotation can leave a tiny residual shear.
            guard CATransform3DIsAffine(matrix) else { return false }
            let m = CATransform3DGetAffineTransform(matrix)
            return abs(m.a - 1) <= 1e-9 && abs(m.d - 1) <= 1e-9
                && abs(m.b) <= 1e-9 && abs(m.c) <= 1e-9
                && abs(m.tx) <= 1e-9 && abs(m.ty) <= 1e-9
        }
        func hasUnitAxes() -> Bool {
            // Require an unrotated host chain even when two rotations
            // cancel in the conversion to window coordinates.
            var view: NSView? = parent
            while let node = view {
                if node.frameCenterRotation != 0 || node.frameRotation != 0 || node.boundsRotation != 0 {
                    return false
                }
                // AppKit's coordinate conversion can miss transforms that
                // a client installed directly on its layer or its children.
                if let layer = node.layer,
                   !aligned(layer.transform) || !aligned(layer.sublayerTransform) {
                    return false
                }
                view = node.superview
            }
            let origin = parent.convert(NSPoint.zero, to: nil)
            let x = parent.convert(NSPoint(x: 1, y: 0), to: nil)
            let y = parent.convert(NSPoint(x: 0, y: 1), to: nil)
            return abs(x.x - origin.x - 1) <= 1e-9 && abs(x.y - origin.y) <= 1e-9
                && abs(y.x - origin.x) <= 1e-9 && abs(y.y - origin.y - 1) <= 1e-9
        }
        let valid = window != nil && hasUnitAxes() && window?.isOpaque == false && window?.colorSpace == .sRGB
            && window?.backingScaleFactor == CGFloat(spec.backingScale)
            && background?.usingColorSpace(.sRGB)?.alphaComponent == 0
            && parent.wantsLayer && !parent.isOpaque && !parent.isFlipped && front.superview === parent
            && front.window === window && !front.isOpaque
            && parent.bounds.width >= CGFloat(spec.side) && parent.bounds.height >= CGFloat(spec.side)
        return Environment(configuration: configuration,
                           reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
                           increasedContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
                           providerAvailable: providerAvailable, validHost: valid)
    }

    private static let build: String = {
        var count = 0
        guard sysctlbyname("kern.osversion", nil, &count, nil, 0) == 0,
              (2...256).contains(count) else { return "" }
        var bytes = [UInt8](repeating: 0, count: count)
        guard sysctlbyname("kern.osversion", &bytes, &count, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
    }()
}
