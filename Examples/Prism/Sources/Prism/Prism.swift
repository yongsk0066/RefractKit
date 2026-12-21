import AppKit
import QuartzCore
import RefractKit

@main
@MainActor
final class Prism: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 792, height: 504),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let chart = Chart()
    private let host = LensHost()
    private let materials = Materials()
    private let status = NSTextField(labelWithString: "")
    private let enabled = NSButton(checkboxWithTitle: "Lens", target: nil, action: nil)
    private let motion = NSButton(checkboxWithTitle: "Move", target: nil, action: nil)
    private let shape = NSSegmentedControl(labels: ["Round", "Ridge"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let sizes = NSSegmentedControl(labels: ["120", "160", "200"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let appearance = NSSegmentedControl(labels: ["System", "Light", "Dark"], trackingMode: .selectOne,
                                                 target: nil, action: nil)
    private var side: Int { [120, 160, 200][sizes.selectedSegment] }
    private var target = CGPoint(x: 0.5, y: 0.5)
    private var preparation: Task<Void, Never>?
    private var link: CADisplayLink?
    private var sweep: Sweep?
    private var suspended = false
    private var installed = false
    private var hiding = false
    private var terminating = false
    private var awaitingSpace = false
    private var rejectedDisplay: CGRect?
    private var panelBounds = CGRect.zero
    private var displayBounds = CGRect.zero

    static func main() {
        let app = NSApplication.shared
        let delegate = Prism()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let commands = NSMenu(title: "Prism")
        commands.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        commands.addItem(.separator())
        commands.addItem(withTitle: "Quit Prism", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "Prism", action: nil, keyEquivalent: "").submenu = commands
        let placement = NSMenu(title: "Lens")
        let shortcuts = [("Left", "\u{f702}"), ("Right", "\u{f703}"), ("Up", "\u{f700}"), ("Down", "\u{f701}")]
        for (index, pair) in shortcuts.enumerated() {
            let item = placement.addItem(withTitle: "Move " + pair.0, action: #selector(nudge(_:)), keyEquivalent: pair.1)
            item.target = self
            item.tag = index
            item.keyEquivalentModifierMask = .option
        }
        main.addItem(withTitle: "Lens", action: nil, keyEquivalent: "").submenu = placement
        NSApp.mainMenu = main

        window.title = "Prism"
        window.contentMinSize = CGSize(width: 700, height: 372)
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        guard let root = window.contentView, let overlay = panel.contentView else { return }
        chart.frame = root.bounds.divided(atDistance: 88, from: .minYEdge).remainder
        chart.autoresizingMask = [.width, .height]
        chart.setAccessibilityElement(true)
        chart.setAccessibilityRole(.image)
        chart.setAccessibilityLabel("Prism wordmark between two circular grids")
        chart.pick = { [weak self] point in self?.pick(point) }
        root.addSubview(chart)
        enabled.state = .on
        shape.selectedSegment = 0
        sizes.selectedSegment = 1
        appearance.selectedSegment = 0
        shape.setAccessibilityLabel("Aperture")
        sizes.setAccessibilityLabel("Surface width in points")
        appearance.setAccessibilityLabel("Window appearance")
        for control: NSControl in [enabled, shape, sizes, appearance, motion] {
            control.target = self
            control.action = #selector(change(_:))
        }
        let bar = NSStackView(views: [enabled, shape, sizes, appearance, motion])
        bar.spacing = 18
        bar.translatesAutoresizingMaskIntoConstraints = false
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.alignment = .center
        status.frame = CGRect(x: 10, y: 12, width: root.bounds.width - 20, height: 18)
        status.autoresizingMask = [.width]
        root.addSubview(bar)
        root.addSubview(status)
        NSLayoutConstraint.activate([
            bar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            bar.centerYAnchor.constraint(equalTo: root.bottomAnchor, constant: -55)
        ])

        panel.title = "Prism Material"
        panel.isOpaque = false
        panel.collectionBehavior.insert(.fullScreenAuxiliary)
        host.view.setAccessibilityElement(false)
        panel.backgroundColor = .clear
        panel.colorSpace = .sRGB
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        overlay.wantsLayer = true
        overlay.addSubview(host.view)
        chart.onAppearanceChange = { [weak self] in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.delegate = self
        panel.delegate = self
        refresh()
        NSApp.activate()
    }

    @objc private func change(_ control: NSControl) {
        if control === motion {
            startMotionIfNeeded()
            return
        }
        if control === appearance {
            let options: [NSAppearance.Name?] = [nil, .aqua, .darkAqua]
            window.appearance = options[appearance.selectedSegment].flatMap(NSAppearance.init(named:))
        }
        refresh()
    }

    private var wantsLens: Bool {
        enabled.state == .on && !terminating && !suspended && !hiding &&
            window.isVisible && !window.isMiniaturized && !NSApp.isHidden
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(nudge(_:)) || (wantsLens && (installed || awaitingSpace))
    }

    @objc private func nudge(_ sender: NSMenuItem) {
        let steps: [CGPoint] = [CGPoint(x: -12, y: 0), CGPoint(x: 12, y: 0),
                                CGPoint(x: 0, y: 12), CGPoint(x: 0, y: -12)]
        guard steps.indices.contains(sender.tag), validateMenuItem(sender) else { return }
        let delta = steps[sender.tag]
        let b = chart.bounds
        let half = CGFloat(side) / 2
        let center = CGPoint(x: target.x * b.width, y: target.y * b.height)
        guard let origin = LensHost.origin(center: center, bounds: b, side: 2 * half) else { return }
        pick(CGPoint(x: origin.x + half + delta.x, y: origin.y + half + delta.y))
    }

    private func pick(_ p: CGPoint) {
        guard chart.bounds.width > 0, chart.bounds.height > 0 else { return }
        motion.state = .off
        stopMotion()
        target = CGPoint(x: min(1, max(0, p.x / chart.bounds.width)),
                         y: min(1, max(0, p.y / chart.bounds.height)))
        if installed { place() } else if awaitingSpace { refresh() }
    }

    private func alignPanel() {
        let rect = window.convertToScreen(chart.convert(chart.bounds, to: nil))
        if panel.frame != rect { panel.setFrame(rect, display: false) }
    }

    private func updateBounds() {
        panelBounds = panel.frame
        guard let screen = panel.screen, screen.backingScaleFactor == panel.backingScaleFactor else {
            displayBounds = .zero
            return
        }
        displayBounds = screen.frame
    }

    @discardableResult
    private func place() -> Bool {
        let b = chart.bounds
        let center = CGPoint(x: target.x * b.width, y: target.y * b.height)
        let edge = CGFloat(side)
        guard let origin = LensHost.origin(center: center, bounds: b, side: edge),
              LensHost.fits(origin, side: edge, panel: panelBounds, display: displayBounds) else {
            hideMaterial()
            awaitingSpace = true
            motion.state = .off
            status.stringValue = "Keep the lens on the display hosting the chart. Move the window or reposition the lens."
            return false
        }
        host.view.setFrameOrigin(origin)
        return true
    }

    private func stopMotion() {
        link?.invalidate()
        link = nil
        sweep = nil
    }

    private func startMotionIfNeeded() {
        stopMotion()
        guard motion.state == .on, Self.allowsAutoMotion(
            installed: installed, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ) else { return }
        let clock = chart.displayLink(target: self, selector: #selector(step(_:)))
        link = clock
        clock.add(to: .main, forMode: .common)
    }

    @objc private func step(_ clock: CADisplayLink) {
        guard link === clock else { return }
        let t = clock.targetTimestamp
        if sweep == nil { sweep = Sweep(origin: target, start: t) }
        if let sweep { target = sweep.position(at: t) }
        place()
    }

    private func clear() {
        stopMotion()
        preparation?.cancel()
        preparation = nil
        installed = false
        motion.isEnabled = false
        awaitingSpace = false
        rejectedDisplay = nil
        host.detach()
    }

    private func hideMaterial() {
        clear()
        if panel.parent === window { window.removeChildWindow(panel) }
        panel.orderOut(nil)
    }

    private func refresh() {
        guard !terminating else { return }
        let workspace = NSWorkspace.shared
        let reduced = workspace.accessibilityDisplayShouldReduceMotion
        if reduced { motion.state = .off }
        guard wantsLens else {
            hideMaterial()
            status.stringValue = "Lens off"
            return
        }
        if let reason = Self.unavailable(transparency: workspace.accessibilityDisplayShouldReduceTransparency,
                                         contrast: workspace.accessibilityDisplayShouldIncreaseContrast,
                                         provider: Availability.providerAvailable) {
            hideMaterial()
            status.stringValue = Self.message(for: RefractionError.disabled(reason))
            return
        }
        clear()
        let ticket = host.generation
        let edge = side
        let kind: Shape = shape.selectedSegment == 1 ? .ridge : .round
        status.stringValue = "Preparing the lens…"
        // Finish the current AppKit notification first. In particular the
        // view may independently have cleared its old screen-dependent state.
        preparation = Task { [weak self, materials] in
            do {
                let field = try await materials.field(kind, side: edge)
                guard let self, !Task.isCancelled, host.generation == ticket else { return }
                // A completion can arrive after AppKit started hiding the
                // parent or after an accessibility preference changed.
                guard wantsLens else {
                    hideMaterial()
                    return
                }
                let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                if reduced { motion.state = .off }
                panel.appearance = window.appearance
                alignPanel()
                host.view.setFrameSize(CGSize(width: edge, height: edge))
                updateBounds()
                guard place() else { return }
                if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
                guard wantsLens, try host.install(field, ticket: ticket) else { return }
                installed = true
                motion.isEnabled = Self.allowsAutoMotion(installed: installed, reduceMotion: reduced)
                let label = kind == .ridge ? "Ridge · uncalibrated   ·   " : ""
                let guidance = reduced ? "Reduce Motion is on." : "Drag or use Option + arrows."
                status.stringValue = "\(label)\(edge) pt at \(Int(panel.backingScaleFactor))×   ·   \(guidance)"
                startMotionIfNeeded()
            } catch {
                guard let self, !Task.isCancelled, host.generation == ticket else { return }
                hideMaterial()
                if case .disabled(.unverifiedConfiguration) = error as? RefractionError {
                    rejectedDisplay = displayBounds
                }
                status.stringValue = Self.message(for: error)
            }
        }
    }

    static func unavailable(transparency: Bool, contrast: Bool, provider: Bool) -> Availability.Reason? {
        if transparency { return .reduceTransparency }
        if contrast { return .increasedContrast }
        return provider ? nil : .noProvider
    }

    static func allowsAutoMotion(installed: Bool, reduceMotion: Bool) -> Bool {
        installed && !reduceMotion
    }

    static func message(for error: Error) -> String {
        guard case .disabled(let reason) = error as? RefractionError else {
            return "Couldn’t prepare the lens. Try Round or switch the lens off and on."
        }
        switch reason {
        case .increasedContrast: return "Increase Contrast is on. The lens is off."
        case .reduceTransparency: return "Reduce Transparency is on. The lens is off."
        case .invalidHost: return "This window can’t host the lens. Try moving it to another display."
        case .noProvider: return "The glass effect needs macOS 26 or later and a compatible build."
        case .profileMismatch: return "This field uses a different optical profile."
        case .unverifiedConfiguration: return "This display, size or system build hasn’t been verified. The lens is off."
        }
    }

    @objc private func accessibilityChanged() { refresh() }
    private func refreshDisplay(_ notification: Notification) {
        // A child panel can lose its screen while we are withdrawing it.
        if notification.object as? NSWindow === window || installed { refresh() }
    }

    func windowDidChangeScreen(_ notification: Notification) { refreshDisplay(notification) }
    func windowDidChangeBackingProperties(_ notification: Notification) { refreshDisplay(notification) }
    private func adjustPlacement(_ notification: Notification) {
        guard notification.object as? NSWindow === window, wantsLens else { return }
        if installed {
            alignPanel()
            updateBounds()
            place()
        } else if awaitingSpace {
            refresh()
        } else if let rejectedDisplay {
            // The chart excludes the toolbar and can change displays
            // before the parent does. Keep the panel hidden until it fits.
            alignPanel()
            if let screen = panel.screen, screen.frame != rejectedDisplay { refresh() }
        }
    }

    func windowDidResize(_ notification: Notification) { adjustPlacement(notification) }
    func windowDidMove(_ notification: Notification) { adjustPlacement(notification) }

    func windowWillMiniaturize(_ notification: Notification) {
        suspended = true
        hideMaterial()
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        suspended = false
        refresh()
    }
    func applicationWillHide(_ notification: Notification) {
        hiding = true
        hideMaterial()
    }

    func applicationDidUnhide(_ notification: Notification) {
        hiding = false
        refresh()
    }

    private func tearDown() {
        guard !terminating else { return }
        terminating = true
        chart.onAppearanceChange = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        panel.delegate = nil
        hideMaterial()
    }

    func applicationWillTerminate(_ notification: Notification) { tearDown() }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === panel {
            enabled.state = .off
            hideMaterial()
            status.stringValue = "Lens off"
        } else {
            tearDown()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
