import AppKit
import QuartzCore

/// A transparent square host for a static field. Install the view in a
/// window with `isOpaque = false`, `backgroundColor = .clear` and
/// `colorSpace = .sRGB`, then call `display`. Changes to the hosting window,
/// point size, screen, appearance or accessibility settings close the lens.
/// Call `clear()` before transforming an ancestor view.
@MainActor
public final class RefractionView: NSView {
    private let front = NSView()
    private var surface: RefractionSurface?
    private var exposure: Exposure?
    public override var isOpaque: Bool { false }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        front.frame = bounds
        front.autoresizingMask = [.width, .height]
        addSubview(front)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError() }

    /// Show a prepared field. A nil field or zero opacity closes the effect.
    /// After a host change, call this method again to recheck eligibility.
    public func display(_ field: EncodedField?, opacity: Float = 1,
                        policy: Availability.Policy = .verifiedOnly) throws {
        guard let field, opacity != 0 else { clear(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        do {
            guard (0...1).contains(opacity) else { throw RefractionError.invalidParameter("opacity") }
            guard let window, let scale = Int(exactly: window.backingScaleFactor), scale == 1 || scale == 2,
                  bounds == CGRect(x: 0, y: 0, width: field.side, height: field.side) else {
                throw RefractionError.disabled(.invalidHost)
            }
            let spec = try SurfaceSpec(side: field.side, backingScale: scale)
            let next: RefractionSurface
            if let surface, surface.spec == spec, surface.verified == (policy == .verifiedOnly) {
                let host = Availability.inspect(parent: self, front: front, spec: spec)
                if case .unavailable(let reason) = Availability.evaluate(host, policy: policy) {
                    throw RefractionError.disabled(reason)
                }
                next = surface
            } else {
                clear()
                next = try RefractionSurface.attach(to: self, below: front, spec: spec, policy: policy)
                surface = next
            }
            let current = try next.place(field, at: .zero)
            guard current.show(opacity: opacity) else { throw RefractionError.detached }
            exposure = current
        } catch {
            clear()
            throw error
        }
    }

    /// Remove the lens and release its current images. Safe to call repeatedly.
    public func clear() {
        guard surface != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let old = surface
        surface = nil
        exposure?.retire()
        exposure = nil
        old?.detach()
    }

    private static let windowChanges = [
        NSWindow.didChangeScreenNotification, NSWindow.willMiniaturizeNotification,
        NSWindow.willCloseNotification
    ]

    private func stopObserving() {
        for name in Self.windowChanges {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.removeObserver(self,
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window !== newWindow {
            clear()
            stopObserving()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObserving()
        guard let window else { return }
        for name in Self.windowChanges {
            NotificationCenter.default.addObserver(self, selector: #selector(environmentDidChange),
                                                   name: name, object: window)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(environmentDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private nonisolated func environmentDidChange(_ notification: Notification) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { clear() }
        } else {
            Task { @MainActor [weak self] in self?.clear() }
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        clear()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        clear()
    }

    public override var frameCenterRotation: CGFloat {
        didSet { if oldValue != frameCenterRotation { clear() } }
    }

    public override var frameRotation: CGFloat {
        didSet { if oldValue != frameRotation { clear() } }
    }

    public override var boundsRotation: CGFloat {
        didSet { if oldValue != boundsRotation { clear() } }
    }

    public override func setBoundsOrigin(_ newOrigin: NSPoint) {
        if bounds.origin != newOrigin { clear() }
        super.setBoundsOrigin(newOrigin)
    }

    public override func setBoundsSize(_ newSize: NSSize) {
        if bounds.size != newSize { clear() }
        super.setBoundsSize(newSize)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        if frame.size != newSize { clear() }
        super.setFrameSize(newSize)
    }
}
