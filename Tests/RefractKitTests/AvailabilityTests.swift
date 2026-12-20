import AppKit
import Testing
@testable import RefractKit

@Suite struct AvailabilityTests {
    @Test func policyAndAccessibility() throws {
        let spec = try SurfaceSpec(side: 160, backingScale: 2)
        func decision(_ policy: Availability.Policy = .verifiedOnly, profile: Int = 1,
                      transparency: Bool = false, contrast: Bool = false,
                      provider: Bool = true, valid: Bool = true) -> Availability.Decision {
            let configuration = Availability.Configuration(systemBuild: "unknown", spec: spec,
                appearance: .light, profileVersion: profile)
            let environment = Availability.Environment(configuration: configuration,
                reduceTransparency: transparency, increasedContrast: contrast,
                providerAvailable: provider, validHost: valid)
            return Availability.evaluate(environment, policy: policy)
        }
        #expect(decision() == .unavailable(.unverifiedConfiguration))
        #expect(decision(.appCompatibility) == .available(verified: false))
        #expect(decision(.appCompatibility, profile: 0) == .unavailable(.profileMismatch))
        for policy in [Availability.Policy.verifiedOnly, .appCompatibility] {
            #expect(decision(policy, valid: false) == .unavailable(.invalidHost))
            #expect(decision(policy, provider: false) == .unavailable(.noProvider))
            #expect(decision(policy, contrast: true) == .unavailable(.increasedContrast))
            #expect(decision(policy, transparency: true, contrast: true) == .unavailable(.reduceTransparency))
        }
        #expect(throws: RefractionError.unsupportedLayout) {
            _ = try SurfaceSpec(side: 160, backingScale: 3)
        }
    }

    @Test func everyVerifiedConfigurationHasAnExactMatch() {
        for c in Availability.verifiedConfigurations {
            let environment = Availability.Environment(configuration: c, reduceTransparency: false,
                increasedContrast: false, providerAvailable: true, validHost: true)
            #expect(Availability.evaluate(environment) == .available(verified: true))
            #expect(Availability.evaluate(environment, policy: .appCompatibility) == .available(verified: false))
            let wrong = Availability.Configuration(systemBuild: c.systemBuild + "-other",
                spec: c.spec, appearance: c.appearance, profileVersion: c.profileVersion)
            let modified = Availability.Environment(configuration: wrong, reduceTransparency: false,
                increasedContrast: false, providerAvailable: true, validHost: true)
            #expect(Availability.evaluate(modified) == .unavailable(.unverifiedConfiguration))
        }
    }

    @Test @MainActor func unattachedViewFailsClosed() throws {
        let view = RefractionView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        let cap = try Lens.sphericalCap(side: 16, radius: 12, aperture: 7, distance: 4, index: 1.1)
        let encoding = try FieldEncoder.encode(cap)
        do {
            try view.display(encoding.field, policy: .appCompatibility)
            Issue.record("Detached host accepted")
        } catch RefractionError.disabled(.invalidHost) {}
        #expect(view.subviews.count == 1)
        #expect(view.hitTest(.zero) == nil)
        try view.display(nil)
        view.clear()
    }
}
