import AppKit
import LoupeWindow
import Metal
import RefractKit
import RefractKitMetal

@main @MainActor
final class MetalLoupe: Loupe {
    static func main() { LoupeWindow.run(MetalLoupe()) }

    let name = "Metal Loupe"
    let movable = true
    let host = NSView(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
    private let front = NSView()
    private var surface: RefractionSurface?
    private var renderer: MapRenderer?
    private var visible: Exposure?
    private var report: ((Error) -> Void)?
    private var queued: Float?
    private var writing = false
    private var generation: UInt64 = 0

    init() {
        host.wantsLayer = true
        front.frame = host.bounds
        host.addSubview(front)
    }

    func enable(policy: Availability.Policy, onError: @escaping (Error) -> Void) throws {
        guard let window = host.window, let scale = Int(exactly: window.backingScaleFactor)
        else { throw RefractionError.disabled(.invalidHost) }
        let spec = try SurfaceSpec(side: 160, backingScale: scale)
        surface = try RefractionSurface.attach(to: host, below: front, spec: spec, policy: policy)
        if renderer == nil { renderer = try MapRenderer() }
        report = onError
    }

    func disable() {
        generation &+= 1
        queued = nil
        report = nil
        visible?.retire()
        visible = nil
        surface?.detach()
        surface = nil
    }

    func move(by offset: Float) {
        queued = offset
        submit()
    }

    // Keep the most recent slider value while the current command finishes.
    private func submit() {
        guard !writing, surface != nil, let renderer, let offset = queued else { return }
        queued = nil
        writing = true
        let token = generation
        do {
            try renderer.draw(offset: offset) { [weak self] field in
                guard let self else { return }
                self.writing = false
                if self.generation == token, let surface = self.surface {
                    do {
                        guard let field else { throw RefractionError.invalidImage }
                        try self.present(field, on: surface)
                    } catch { self.report?(error) }
                }
                self.submit()
            }
        } catch {
            writing = false
            report?(error)
        }
    }

    private func present(_ field: EncodedField, on surface: RefractionSurface) throws {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let next = try surface.place(field, at: .zero)
        guard next.show(opacity: 1) else { throw RefractionError.detached }
        visible?.retire()
        visible = next
    }
}
