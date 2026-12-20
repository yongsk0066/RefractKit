import AppKit
import Testing
@testable import RefractKit

@Suite @MainActor struct AttachmentTests {
    /// The window stays out of the window list. Test the actual sibling
    /// arrangement without inspecting or changing any desktop content.
    @Test func warmAttachRewarmAndDetach() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 160, height: 160)
        let window = NSWindow(contentRect: frame, styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.colorSpace = .sRGB
        let parent = NSView(frame: frame)
        parent.wantsLayer = true
        window.contentView = parent
        let front = NSView(frame: frame)
        parent.addSubview(front)
        let spec = try SurfaceSpec(side: 160, backingScale: Int(window.backingScaleFactor))
        let snapshot = Availability.inspect(parent: parent, front: front, spec: spec)
        #expect(snapshot.validHost)
        #expect(!Availability.inspect(parent: parent, front: NSView(frame: frame), spec: spec).validHost)
        window.isOpaque = true
        #expect(!Availability.inspect(parent: parent, front: front, spec: spec).validHost)
        window.isOpaque = false

        window.backgroundColor = .white
        #expect(!Availability.inspect(parent: parent, front: front, spec: spec).validHost)
        window.backgroundColor = .clear
        let policy = Availability.Policy.appCompatibility
        if case .unavailable(let reason) = Availability.evaluate(snapshot, policy: policy) {
            do {
                _ = try RefractionSurface.attach(to: parent, below: front, spec: spec, policy: policy)
                Issue.record("Unavailable configuration installed a carrier")
            } catch RefractionError.disabled(let error) {
                #expect(error == reason)
            }
            #expect(parent.subviews.count == 1)
            return
        }
        let sample = try Lens.sphericalCap(side: 160, radius: 112, aperture: 56, distance: 90, index: 1.1)
        let encoded = try FieldEncoder.encode(sample, range: 0...136)
        let field = try #require(encoded.field)
        let surface = try RefractionSurface.attach(to: parent, below: front, spec: spec, policy: policy)
        defer { surface.detach() }
        #expect(parent.subviews.count == 2)
        #expect(parent.subviews.last === front)
        let carrier = try #require(parent.subviews.first)
        #expect(carrier.hitTest(NSPoint(x: 64, y: 64)) == nil)
        #expect(!surface.prepareTranslation(at: .zero))
        try surface.warm(field)
        #expect(!surface.writer.canTranslate(to: .zero, opticalScale: field.opticalScale))
        let start = CGPoint(x: 37, y: 81)
        #expect(!surface.prepareTranslation(at: CGPoint(x: CGFloat.nan, y: 0)))
        #expect(surface.prepareTranslation(at: start))
        #expect(surface.writer.canTranslate(to: CGPoint(x: 43, y: 75), opticalScale: field.opticalScale))
        #expect(!surface.writer.canTranslate(to: CGPoint(x: 43.1, y: 75), opticalScale: field.opticalScale))
        #expect(!surface.writer.canTranslate(to: start, opticalScale: field.opticalScale.nextUp))
        let reserved = try #require(surface.writer.tryTranslate(field, to: start))
        #expect(!surface.prepareTranslation(at: .zero))
        #expect(reserved.show(opacity: 1))
        #expect(!surface.prepareTranslation(at: .zero))
        reserved.retire()
        #expect(!surface.prepareTranslation(at: start))
        let first = try surface.place(field, at: .zero)
        #expect(first.show(opacity: 1))
        let other = try Lens.sphericalCap(side: 80, radius: 56, aperture: 28, distance: 45, index: 1.1)
        let wrongSize = try #require(FieldEncoder.encode(other).field)
        #expect(throws: RefractionError.unsupportedLayout) { try surface.warm(wrongSize) }
        #expect(first.show(opacity: 1))
        #expect(surface.writer.canTranslate(to: .zero, opticalScale: field.opticalScale))
        try surface.warm(field)
        surface.requirePlacement()
        #expect(surface.writer.previousMap === field.map)
        #expect(!first.show(opacity: 1))
        #expect(!surface.writer.canTranslate(to: .zero, opticalScale: field.opticalScale))
        let second = try surface.place(field, at: CGPoint(x: 0.5, y: 1))
        #expect(second.show(opacity: 1))
        surface.detach()
        #expect(!second.show(opacity: 1))
        #expect(!surface.prepareTranslation(at: .zero))
        #expect(parent.subviews.count == 1 && parent.subviews.first === front)
        second.retire()
        do {
            _ = try surface.place(field, at: .zero)
            Issue.record("Detached surface accepted a field")
        } catch RefractionError.detached {}
    }

    @Test func staticHostRechecksAndReleases() throws {
        _ = NSApplication.shared
        let rect = CGRect(x: 0, y: 0, width: 160, height: 160)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.colorSpace = .sRGB
        window.backgroundColor = .clear
        window.isOpaque = false
        let view = RefractionView(frame: rect)
        window.contentView = view
        let lens = try Lens.sphericalCap(side: 160, radius: 112, aperture: 56, distance: 90, index: 1.1)
        let field = try #require(FieldEncoder.encode(lens, range: 0...136).field)
        let spec = try SurfaceSpec(side: field.side, backingScale: Int(window.backingScaleFactor))
        let front = try #require(view.subviews.first)
        let host = Availability.inspect(parent: view, front: front, spec: spec)
        let policy = Availability.Policy.appCompatibility
        guard case .available = Availability.evaluate(host, policy: policy) else {
            #expect(throws: RefractionError.self) { try view.display(field, policy: policy) }
            #expect(view.subviews.count == 1)
            return
        }

        try view.display(field, policy: policy)
        let carrier = try #require(view.subviews.first)
        #expect(carrier !== front && view.subviews.count == 2)
        try view.display(field, opacity: 0.4, policy: policy)
        #expect(view.subviews.first === carrier)
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
        #expect(view.subviews.count == 1)
        try view.display(field, policy: policy)
        view.viewDidChangeBackingProperties()
        #expect(view.subviews.count == 1)
        try view.display(field, policy: policy)
        view.viewDidChangeEffectiveAppearance()
        #expect(view.subviews.count == 1)
        try view.display(field, policy: policy)
        #expect(throws: RefractionError.invalidParameter("opacity")) {
            try view.display(field, opacity: .infinity, policy: policy)
        }
        #expect(view.subviews.count == 1)
        try view.display(field, policy: policy)
        window.isOpaque = true
        #expect(throws: RefractionError.disabled(.invalidHost)) {
            try view.display(field, policy: policy)
        }
        #expect(view.subviews.count == 1)
        window.isOpaque = false
        try view.display(field, policy: policy)
        view.setBoundsOrigin(NSPoint(x: 2, y: 0))
        #expect(view.subviews.count == 1)
        view.setBoundsOrigin(.zero)
        try view.display(field, policy: policy)
        view.setBoundsSize(NSSize(width: 155, height: 160))
        #expect(view.subviews.count == 1)
        view.setBoundsSize(rect.size)
        try view.display(field, policy: policy)
        view.setFrameSize(NSSize(width: 80, height: 80))
        #expect(view.subviews.count == 1)
        #expect(view.hitTest(.zero) == nil)
        view.clear()
    }

    @Test func inspectRejectsScaledAndRotatedCoordinates() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 480, height: 480)
        let window = NSWindow(contentRect: frame, styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.colorSpace = .sRGB
        let root = try #require(window.contentView)
        let square = NSRect(x: 0, y: 0, width: 160, height: 160)
        let parent = NSView(frame: square)
        parent.wantsLayer = true
        root.addSubview(parent)
        let front = NSView(frame: square)
        parent.addSubview(front)
        let spec = try SurfaceSpec(side: 160, backingScale: Int(window.backingScaleFactor))
        func accepted() -> Bool {
            Availability.inspect(parent: parent, front: front, spec: spec).validHost
        }
        #expect(accepted())
        parent.frame = CGRect(x: 0, y: 0, width: 320, height: 320)
        parent.bounds = square
        #expect(!accepted())
        parent.frame = square
        parent.bounds = square
        #expect(accepted())
        parent.frameRotation = 12
        #expect(!accepted())
        parent.frameRotation = 0
        #expect(accepted())
        // A counter-rotation can make the final unit vectors look correct.
        parent.frameRotation = 15
        parent.boundsRotation = -15
        #expect(!accepted())
        parent.boundsRotation = 0
        parent.frameRotation = 0
        #expect(accepted())
        let layer = try #require(parent.layer)
        layer.transform = CATransform3DMakeScale(1.2, 1, 1)
        #expect(!accepted())
        layer.transform = CATransform3DIdentity
        layer.sublayerTransform = CATransform3DMakeRotation(.pi / 7, 0, 0, 1)
        #expect(!accepted())
        layer.sublayerTransform = CATransform3DIdentity
        #expect(accepted())
        var transform = CATransform3DIdentity
        transform.m34 = 1.0 / 256
        layer.transform = transform
        #expect(!accepted())
        layer.transform = CATransform3DIdentity
        #expect(accepted())
        root.bounds = CGRect(x: 0, y: 0, width: 240, height: 240)
        #expect(!accepted())
    }

    @Test func aRetainedWindowCannotKeepItsLensOpen() throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 160, height: 160)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        window.backgroundColor = .clear
        window.isOpaque = false
        let root = try #require(window.contentView)
        let view = RefractionView(frame: rect)
        root.addSubview(view)
        let spec = try SurfaceSpec(side: 160, backingScale: Int(window.backingScaleFactor))
        let front = try #require(view.subviews.first)
        func inspect() -> Availability.Environment {
            Availability.inspect(parent: view, front: front, spec: spec)
        }
        #expect(inspect().validHost)
        let parent = NSView(frame: rect)
        root.addSubview(parent)
        parent.addSubview(view)
        parent.frameCenterRotation = 8
        #expect(!inspect().validHost)
        parent.frameCenterRotation = 0
        #expect(inspect().validHost)
        let field = try #require(FieldEncoder.encode(
            Lens.sphericalCap(side: 160, radius: 112, aperture: 56, distance: 90, index: 1.1)).field)
        guard case .available = Availability.evaluate(inspect(), policy: .appCompatibility) else {
            window.close()
            return
        }
        try view.display(field, policy: .appCompatibility)
        view.frameCenterRotation = 12
        #expect(view.subviews.count == 1)
        #expect(!inspect().validHost)
        view.frameCenterRotation = 0
        try view.display(field, policy: .appCompatibility)
        NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: window)
        #expect(view.subviews.count == 1)
        try view.display(field, policy: .appCompatibility)
        window.close()
        #expect(view.subviews.count == 1)
    }
}
