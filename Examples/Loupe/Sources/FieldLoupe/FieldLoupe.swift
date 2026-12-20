import AppKit
import LoupeWindow
import RefractKit

@main @MainActor
final class FieldLoupe: NSObject, Loupe {
    static func main() {
        LoupeWindow.run(FieldLoupe())
    }

    let name = "Field Loupe"
    let movable = true
    private let view = RefractionView(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
    var host: NSView { view }
    private var source: (shape: Shape, field: OpticalField)?
    private var offset = 0.0
    private var active: Availability.Policy?
    private var report: ((Error) -> Void)?

    private let shape = NSSegmentedControl(labels: ["Capsule", "Tile", "Pair"], trackingMode: .selectOne,
                                            target: nil, action: nil)
    private let scaling = NSSegmentedControl(labels: ["Relative", "Fixed points"], trackingMode: .selectOne,
                                              target: nil, action: nil)
    private let angle = NSSlider(value: -18, minValue: -180, maxValue: 180, target: nil, action: nil)
    private let size = NSSlider(value: 100, minValue: 65, maxValue: 114, target: nil, action: nil)
    private let angleValue = NSTextField(labelWithString: "")
    private let scaleValue = NSTextField(labelWithString: "")
    private let diagnostic = NSTextField(labelWithString: "")
    private lazy var panel = makePanel()
    var controls: NSView? { panel }

    private func makePanel() -> NSView {
        let box = NSView(frame: CGRect(x: 0, y: 0, width: 520, height: 158))
        func place(_ item: NSControl, at x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ title: String) {
            item.frame = CGRect(x: x, y: y, width: width, height: 26)
            item.setAccessibilityLabel(title)
            item.target = self
            item.action = #selector(update)
            box.addSubview(item)
        }
        shape.selectedSegment = 0
        scaling.selectedSegment = 0
        place(shape, at: 19, 115, 244, "Shape")
        place(scaling, at: 281, 115, 220, "Displacement scaling")
        func knob(_ slider: NSSlider, _ title: String, _ value: NSTextField, x: CGFloat, width: CGFloat) {
            let label = NSTextField(labelWithString: title)
            label.frame = CGRect(x: x, y: 73, width: 44, height: 19)
            box.addSubview(label)
            place(slider, at: x + 44, 69, width - 94, title)
            value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            value.alignment = .right
            value.frame = CGRect(x: x + width - 48, y: 72, width: 48, height: 20)
            box.addSubview(value)
        }
        knob(angle, "Angle", angleValue, x: 20, width: 242)
        knob(size, "Scale", scaleValue, x: 282, width: 218)
        scaling.setToolTip("Scale the displacement with the shape.", forSegment: 0)
        scaling.setToolTip("Keep displacement distances in points.", forSegment: 1)
        let inspect = NSButton(title: "Inspect vortex", target: self, action: #selector(inspectVortexFit))
        inspect.frame = CGRect(x: 12, y: 13, width: 128, height: 32)
        box.addSubview(inspect)
        let encode = NSButton(title: "Inspect map", target: self, action: #selector(inspectMap))
        encode.frame = CGRect(x: 144, y: 13, width: 112, height: 32)
        box.addSubview(encode)
        diagnostic.frame = CGRect(x: 262, y: 8, width: 238, height: 40)
        diagnostic.maximumNumberOfLines = 2
        diagnostic.font = .systemFont(ofSize: 12)
        diagnostic.textColor = .secondaryLabelColor
        box.addSubview(diagnostic)
        update()
        return box
    }

    func enable(policy: Availability.Policy, onError: @escaping (Error) -> Void) throws {
        active = policy
        report = onError
        try draw()
    }

    func disable() {
        active = nil
        report = nil
        view.clear()
    }

    func move(by offset: Float) {
        guard self.offset != Double(offset) else { return }
        self.offset = Double(offset)
        update()
    }

    private func preview() throws -> OpticalField {
        guard let selected = Shape(rawValue: shape.selectedSegment) else {
            throw RefractionError.invalidParameter("shape")
        }
        let field: OpticalField
        if let source, source.shape == selected {
            field = source.field
        } else {
            field = try selected.makeField()
            source = (selected, field)
        }
        return try makeFieldPreview(field, percent: size.doubleValue, degrees: angle.doubleValue,
                                    offset: offset, rule: scaling.selectedSegment == 0 ? .relativeToShape : .fixedPoints)
    }

    private func draw() throws {
        guard let active else { return }
        let result = try FieldEncoder.encode(preview(), range: encodingRange)
        try view.display(result.field, policy: active)
    }

    @objc private func update() {
        angleValue.stringValue = String(format: "%.0f°", angle.doubleValue)
        scaleValue.stringValue = String(format: "%.0f%%", size.doubleValue)
        diagnostic.stringValue = "Inspect this map or a rotating field."
        do { try draw() } catch { report?(error) }
    }

    private func announceResult() {
        NSAccessibility.post(element: diagnostic, notification: .announcementRequested,
                             userInfo: [.announcement: diagnostic.stringValue,
                                       .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func inspectMap() {
        defer { announceResult() }
        do {
            let result = try FieldEncoder.analyze(preview(), range: encodingRange)
            if let edge = result.edge {
                diagnostic.stringValue = String(format: "Map · %d visible edges\nRMS %.4f pt    p95 %.4f pt",
                                                edge.count, edge.rms, edge.p95)
            } else {
                diagnostic.stringValue = "No visible edge to measure."
            }
        } catch { diagnostic.stringValue = "Map unavailable." }
    }

    @objc private func inspectVortexFit() {
        defer { announceResult() }
        do {
            let result = try inspectVortex()
            if let loop = result.topology.holeCirculation, let edge = result.edge {
                diagnostic.stringValue = String(format: "Vortex · circulation %.1f pt²\nEdge error %.2f pt RMS",
                                                loop.integral.maximum, edge.rms)
            } else {
                diagnostic.stringValue = "No measured loop."
            }
        } catch { diagnostic.stringValue = "Fit unavailable." }
    }
}
