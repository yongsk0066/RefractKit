import AppKit
import RefractKit

@MainActor
public protocol Loupe: AnyObject {
    var host: NSView { get }
    var name: String { get }
    var movable: Bool { get }
    var controls: NSView? { get }
    func enable(policy: Availability.Policy, onError: @escaping (Error) -> Void) throws
    func move(by offset: Float)
    func disable()
}

public extension Loupe {
    var movable: Bool { false }
    var controls: NSView? { nil }
    func move(by offset: Float) {}
}

@MainActor
public final class LoupeWindow: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let demo: any Loupe
    private let chart = TestChart(frame: CGRect(x: 0, y: 96, width: 520, height: 256))
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 352),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let overlay = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 160, height: 160),
                                   styleMask: .borderless, backing: .buffered, defer: false)
    private let status = NSTextField(labelWithString: "")
    private let toggle = NSButton(checkboxWithTitle: "Show lens", target: nil, action: nil)
    private let offset = NSSlider(value: 0, minValue: -18, maxValue: 18, target: nil, action: nil)
    private var ready = false
    private var pending = false
    private var minimizing = false
    private var hiding = false
    private let policy: Availability.Policy = CommandLine.arguments.contains("--try-unverified")
        ? .appCompatibility : .verifiedOnly

    public static func run(_ demo: any Loupe) {
        let app = NSApplication.shared
        let delegate = LoupeWindow(demo)
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private init(_ demo: any Loupe) {
        self.demo = demo
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let item = main.addItem(withTitle: demo.name, action: nil, keyEquivalent: "")
        let commands = NSMenu(title: demo.name)
        commands.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)),
                         keyEquivalent: "w")
        commands.addItem(.separator())
        commands.addItem(withTitle: "Quit " + demo.name, action: #selector(NSApplication.terminate(_:)),
                         keyEquivalent: "q")
        item.submenu = commands
        NSApplication.shared.mainMenu = main
        chart.setAccessibilityElement(true)
        chart.setAccessibilityRole(.image)
        chart.setAccessibilityLabel("Loupe test chart with a grid, blue circle and reference marks")
        window.title = demo.name
        window.isReleasedWhenClosed = false
        window.colorSpace = .sRGB
        guard let root = window.contentView else { return }
        if let controls = demo.controls {
            controls.setFrameOrigin(CGPoint(x: 0, y: chart.frame.minY))
            chart.setFrameOrigin(CGPoint(x: 0, y: controls.frame.maxY))
            window.setContentSize(CGSize(width: chart.frame.width, height: chart.frame.maxY))
            root.addSubview(controls)
        }
        window.center()
        root.addSubview(chart)
        toggle.state = .on
        toggle.target = self
        toggle.action = #selector(refresh)
        toggle.frame = CGRect(x: 20, y: 52, width: 120, height: 24)
        root.addSubview(toggle)
        if demo.movable {
            offset.target = self
            offset.action = #selector(move)
            offset.setAccessibilityLabel("Lens position")
            offset.frame = CGRect(x: 155, y: 52, width: 344, height: 24)
            if demo.controls != nil {
                let position = NSTextField(labelWithString: "Position")
                position.frame = CGRect(x: 156, y: 54, width: 60, height: 19)
                root.addSubview(position)
                offset.frame = CGRect(x: 219, y: 52, width: 280, height: 24)
            }
            root.addSubview(offset)
        }
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.frame = CGRect(x: 20, y: 14, width: 480, height: 28)
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byWordWrapping
        root.addSubview(status)

        overlay.isReleasedWhenClosed = false
        overlay.ignoresMouseEvents = true
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.colorSpace = .sRGB
        // Use the same material as the reference chart, even for an
        // unlisted build. Leave the main window's appearance alone.
        if policy == .appCompatibility { overlay.appearance = NSAppearance(named: .darkAqua) }
        overlay.title = "Loupe Material"
        overlay.contentView = demo.host
        window.makeKeyAndOrderFront(nil)
        window.delegate = self
        overlay.delegate = self
        chart.appearanceChanged = { [weak self] in self?.scheduleRefresh() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(scheduleRefresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        ready = true
        refresh()
        NSApplication.shared.activate()
    }

    // Closing the lens can drop the child relationship. Recalculate
    // the position even if the chart moved while the lens was hidden.
    private func showOverlay() {
        let point = window.convertPoint(toScreen: CGPoint(x: chart.frame.midX - 80, y: chart.frame.midY - 80))
        overlay.setFrameOrigin(point)
        if overlay.parent !== window { window.addChildWindow(overlay, ordered: .above) }
    }

    private func hideOverlay() {
        if overlay.parent === window { window.removeChildWindow(overlay) }
        overlay.orderOut(nil)
    }

    private func suspendLens() {
        demo.disable()
        offset.isEnabled = false
        hideOverlay()
    }

    @objc private func refresh() {
        guard ready else { return }
        guard !hiding, !minimizing, !window.isMiniaturized, window.isVisible,
              !NSApplication.shared.isHidden else {
            suspendLens()
            return
        }
        demo.disable()
        offset.isEnabled = false
        guard toggle.state == .on else {
            hideOverlay()
            status.stringValue = "Lens off"
            return
        }
        do {
            showOverlay()
            try demo.enable(policy: policy) { [weak self] error in self?.report(error) }
            offset.isEnabled = true
            let mode = policy == .verifiedOnly ? "Verified configuration" : "Compatibility mode"
            status.stringValue = demo.controls == nil ? mode : mode + " · custom shape"
            move()
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        suspendLens()
        guard let failure = error as? RefractionError, case .disabled(let reason) = failure else {
            status.stringValue = "The lens could not load. Switch it off and on to try again."
            return
        }
        status.stringValue = switch reason {
        case .reduceTransparency: "Reduce Transparency is on."
        case .increasedContrast: "Increase Contrast is on."
        case .noProvider: "This build needs native glass support and macOS 26 or later."
        case .invalidHost: "The lens needs an unscaled transparent host on one display."
        case .profileMismatch: "The field and display profiles have different versions."
        case .unverifiedConfiguration: "No matching profile. Run with --try-unverified to preview the effect."
        }
    }

    @objc private func move() { demo.move(by: offset.floatValue) }

    @objc private func scheduleRefresh() {
        guard ready, !pending else { return }
        pending = true
        // Close immediately. Recheck both windows on the next main turn,
        // after AppKit has finished updating their backing properties.
        demo.disable()
        Task { @MainActor [weak self] in
            self?.pending = false
            self?.refresh()
        }
    }

    public func windowDidChangeScreen(_ notification: Notification) { scheduleRefresh() }
    public func windowDidChangeBackingProperties(_ notification: Notification) { scheduleRefresh() }

    public func windowWillMiniaturize(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        minimizing = true
        suspendLens()
    }

    public func windowDidDeminiaturize(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        minimizing = false
        scheduleRefresh()
    }

    public func applicationWillHide(_ notification: Notification) {
        hiding = true
        suspendLens()
    }

    public func applicationDidUnhide(_ notification: Notification) {
        hiding = false
        scheduleRefresh()
    }

    public func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else {
            toggle.state = .off
            suspendLens()
            status.stringValue = "Lens off"
            return
        }
        ready = false
        overlay.delegate = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        demo.disable()
        hideOverlay()
        overlay.close()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        ready = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        suspendLens()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
