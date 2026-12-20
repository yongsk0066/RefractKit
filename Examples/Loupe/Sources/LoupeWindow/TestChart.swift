import AppKit

/// The chart and the material belong to two separate windows. Moving the
/// parent moves both windows without changing the optical field.
@MainActor final class TestChart: NSView {
    var appearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        appearanceChanged?()
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let base = NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1)
        let ink = NSColor(srgbRed: 0.08, green: 0.12, blue: 0.18, alpha: 1)
        let blue = NSColor(srgbRed: 0.24, green: 0.47, blue: 0.84, alpha: 1)
        (dark ? ink : base).setFill()
        bounds.fill()

        let grid = NSBezierPath()
        for x in stride(from: bounds.midX.truncatingRemainder(dividingBy: 16), to: bounds.width, by: 16) {
            grid.move(to: CGPoint(x: x, y: 0))
            grid.line(to: CGPoint(x: x, y: bounds.height))
        }
        for y in stride(from: bounds.midY.truncatingRemainder(dividingBy: 16), to: bounds.height, by: 16) {
            grid.move(to: CGPoint(x: 0, y: y))
            grid.line(to: CGPoint(x: bounds.width, y: y))
        }
        (dark ? base : ink).withAlphaComponent(0.18).setStroke()
        grid.lineWidth = 0.75
        grid.stroke()

        blue.setFill()
        NSBezierPath(ovalIn: CGRect(x: bounds.midX + 10, y: bounds.midY - 41,
                                    width: 98, height: 98)).fill()
        let type = NSAttributedString(string: "Loupe", attributes: [
            .font: NSFont.systemFont(ofSize: 54, weight: .medium),
            .foregroundColor: dark ? base : ink
        ])
        type.draw(at: CGPoint(x: bounds.midX - 105, y: bounds.midY - type.size().height / 2))
        for i in 0...8 {
            (dark ? base : ink).setFill()
            let height = i % 4 == 0 ? 12 : 6
            CGRect(x: bounds.midX - 32 + CGFloat(i * 8), y: bounds.midY - 44,
                   width: 1.5, height: CGFloat(height)).fill()
        }
    }
}
