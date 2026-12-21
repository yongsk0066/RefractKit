import AppKit
import Metal
import RefractKit
import RefractKitMetal
import Testing
@testable import Prism

@Suite @MainActor
struct PrismTests {
    @Test func theWholeSurfaceFitsAfterResizing() {
        for side: CGFloat in [120, 160, 200] {
            let bounds = CGRect(x: 12, y: 7, width: 660, height: 320)
            for point in [CGPoint.zero, CGPoint(x: 5000, y: -84), CGPoint(x: 320, y: 216)] {
                let origin = LensHost.origin(center: point, bounds: bounds, side: side)
                #expect(origin != nil)
                if let origin {
                    #expect(bounds.contains(CGRect(origin: origin, size: CGSize(width: side, height: side))))
                }
            }
            let short = CGRect(x: 0, y: 0, width: 640, height: side - 1)
            #expect(LensHost.origin(center: .zero, bounds: short, side: side) == nil)
        }
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice()?.hasUnifiedMemory == true))
    func aLateMetalCompletionCannotOpenANewAttachment() async throws {
        _ = NSApplication.shared
        let renderer = try Ridge()
        let host = LensHost()
        let command = try #require(renderer.queue.makeCommandBuffer())
        let gate = try #require(renderer.queue.device.makeSharedEvent())
        let ticket = host.generation
        command.encodeWaitForEvent(gate, value: 1)
        let pool = try FieldPool(device: renderer.queue.device, side: 160)
        let output = try renderer.encode(pool: pool, into: command)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            command.addCompletedHandler { _ in done.resume() }
            command.commit()
            #expect(!output.isReady)
            host.detach()
            gate.signaledValue = 1
        }
        #expect(command.status == .completed)
        let field = try #require(output.encodedField(opticalScale: 272))
        let accepted = try host.install(field, ticket: ticket)
        #expect(!accepted)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice()?.hasUnifiedMemory == true))
    func bothShapesUseSquaredPointUnits() async throws {
        let maker = Materials()
        for side in [120, 160, 200] {
            for shape in [Shape.round, .ridge] {
                let field = try await maker.field(shape, side: side)
                #expect(field.side == side)
                #expect(abs(field.opticalScale - 272 * pow(Double(side) / 160, 2)) < 1e-8)
            }
        }
    }

    @Test func anUnlistedSurfaceStaysClosed() throws {
        _ = NSApplication.shared
        let spec = try SurfaceSpec(side: 137, backingScale: 2)
        let config = Availability.Configuration(systemBuild: "unlisted", spec: spec, appearance: .light)
        let test = Availability.Environment(configuration: config, reduceTransparency: false,
                                             increasedContrast: false, providerAvailable: true, validHost: true)
        #expect(Availability.evaluate(test) == .unavailable(.unverifiedConfiguration))
        #expect(Prism.message(for: RefractionError.disabled(.unverifiedConfiguration)).contains("off"))
    }

    @Test func sweepDoesNotIntegrateFrameCount() {
        let sweep = Sweep(origin: CGPoint(x: 0.2, y: 0.8), start: 20)
        #expect(sweep.position(at: 20) == sweep.origin)
        for hz in [30, 60, 120, 240] {
            for i in 0...6 * hz {
                let point = sweep.position(at: 20 + Double(i) / Double(hz))
                #expect((0...1).contains(point.x) && (0...1).contains(point.y))
                if i.isMultiple(of: hz / 30) {
                    #expect(point == sweep.position(at: 20 + Double(i / (hz / 30)) / 30))
                }
            }
        }
        #expect(abs(sweep.position(at: 21.5).x - 0.835) < 1e-12)
        #expect(abs(sweep.position(at: 27.5).x - 0.835) < 1e-12)
    }

    @Test func motionIsOptInAndRequiresAnAttachment() {
        for installed in [false, true] {
            #expect(!Prism.allowsAutoMotion(installed: installed, reduceMotion: true))
            #expect(Prism.allowsAutoMotion(installed: installed, reduceMotion: false) == installed)
        }
    }

    @Test func movingBetweenHostsRechecksEligibility() async throws {
        _ = NSApplication.shared
        let host = LensHost()
        let maker = Materials()
        let rect = CGRect(x: 0, y: 0, width: 160, height: 160)
        let field = try await maker.field(.round, side: 160)
        let front = try #require(host.view.subviews.first)
        let left = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        let right = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        defer {
            left.close()
            right.close()
        }
        for window in [left, right] {
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.colorSpace = .sRGB
        }
        for window in [left, right] {
            let oldTicket = host.generation
            host.detach()
            window.contentView = host.view
            let spec = try SurfaceSpec(side: field.side, backingScale: Int(window.backingScaleFactor))
            let facts = Availability.inspect(parent: host.view, front: front, spec: spec)
            if case .unavailable(let reason) = Availability.evaluate(facts) {
                #expect(throws: RefractionError.disabled(reason)) {
                    try host.install(field, ticket: host.generation)
                }
                #expect(host.view.subviews.count == 1)
                continue
            }
            let installed = try host.install(field, ticket: host.generation)
            #expect(installed)
            let carrier = try #require(host.view.subviews.first)
            #expect(carrier !== front)
            let stale = try host.install(field, ticket: oldTicket)
            #expect(!stale && host.view.subviews.first === carrier)
            NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
            #expect(host.view.subviews.count == 1)
            host.detach()
            try host.install(field, ticket: host.generation)
            #expect(host.view.subviews.count == 2)
            host.view.viewDidChangeBackingProperties()
            #expect(host.view.subviews.count == 1)
            host.detach()
            host.view.removeFromSuperview()
        }
    }

    @Test func hostPolicyReevaluatesOnScaleAndAccessibilityChanges() throws {
        for config in Availability.verifiedConfigurations {
            let scale = config.spec.backingScale == 2 ? 1 : 2
            let adjacent = Availability.Configuration(
                systemBuild: config.systemBuild,
                spec: try SurfaceSpec(side: config.spec.side, backingScale: scale),
                appearance: config.appearance
            )
            func result(_ target: Availability.Configuration, transparency: Bool, contrast: Bool) -> Availability.Decision {
                Availability.evaluate(.init(configuration: target, reduceTransparency: transparency,
                                             increasedContrast: contrast, providerAvailable: true, validHost: true))
            }
            #expect(result(config, transparency: true, contrast: false) == .unavailable(.reduceTransparency))
            #expect(result(config, transparency: false, contrast: true) == .unavailable(.increasedContrast))
            if !Availability.verifiedConfigurations.contains(adjacent) {
                #expect(result(adjacent, transparency: false, contrast: false) == .unavailable(.unverifiedConfiguration))
            }
            #expect(result(config, transparency: false, contrast: false) == .available(verified: true))
        }
    }
}

extension PrismTests {
    @Test func aPanelSpanningTwoDisplaysCannotCarryItsCalibrationAcrossTheSeam() {
        let panel = CGRect(x: -675, y: 30, width: 950, height: 540)
        let left = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let right = CGRect(x: 0, y: -100, width: 1920, height: 1080)
        for side: CGFloat in [120, 160, 200] {
            let edge = CGPoint(x: 675 - side, y: 60)
            let across = CGPoint(x: 675 - side + 0.5, y: 60)
            let other = CGPoint(x: 675, y: 60)
            #expect(LensHost.fits(edge, side: side, panel: panel, display: left))
            #expect(!LensHost.fits(across, side: side, panel: panel, display: left))
            #expect(!LensHost.fits(across, side: side, panel: panel, display: right))
            #expect(!LensHost.fits(other, side: side, panel: panel, display: left))
            #expect(LensHost.fits(other, side: side, panel: panel, display: right))
            #expect(!LensHost.fits(edge, side: side, panel: panel, display: .zero))
        }
    }

    @Test func preflightReportsAccessBeforePreparingTheMaterial() {
        for mask in 0..<8 {
            let transparency = mask & 1 != 0, contrast = mask & 2 != 0, provider = mask & 4 != 0
            let result = Prism.unavailable(transparency: transparency, contrast: contrast, provider: provider)
            let expected: Availability.Reason? = transparency ? .reduceTransparency :
                (contrast ? .increasedContrast : (provider ? nil : .noProvider))
            #expect(result == expected)
        }
    }
}
