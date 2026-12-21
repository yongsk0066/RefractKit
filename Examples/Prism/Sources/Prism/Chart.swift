import AppKit

/// All marks belong to the ordinary document window. The child panel
/// above it contains only the transparent material.
final class Chart: NSView {
    var pick: ((CGPoint) -> Void)?
    var onAppearanceChange: (() -> Void)?

    override var isOpaque: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        onAppearanceChange?()
    }

    override func mouseDown(with event: NSEvent) { select(event) }
    override func mouseDragged(with event: NSEvent) { select(event) }

    private func select(_ event: NSEvent) {
        pick?(convert(event.locationInWindow, from: nil))
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        func color(_ rgb: Int) -> NSColor {
            NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                    green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        let paper = color(dark ? 0x101828 : 0xf8f7f1)
        let ink = color(dark ? 0xf7faff : 0x152445)
        let blue = color(dark ? 0x7bb5ff : 0x115dec)
        let accent = color(dark ? 0xff9359 : 0xfb6438)
        let w = bounds.width, h = bounds.height, cx = bounds.midX, cy = bounds.midY
        paper.setFill()
        bounds.fill()
        for n in 0...1 {
            let grid = NSBezierPath()
            let step: CGFloat = n == 0 ? 12 : 60
            for x in stride(from: cx.truncatingRemainder(dividingBy: step), through: w, by: step) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.line(to: CGPoint(x: x, y: h))
            }
            for y in stride(from: cy.truncatingRemainder(dividingBy: step), through: h, by: step) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.line(to: CGPoint(x: w, y: y))
            }
            blue.withAlphaComponent(n == 0 ? 0.14 : 0.25).setStroke()
            grid.lineWidth = 0.5
            grid.stroke()
        }

        // A fixed pitch makes distortion legible when the window grows.
        for sign: CGFloat in [-1, 1] {
            let center = CGPoint(x: cx + sign * w * 0.39, y: cy)
            let rings = NSBezierPath()
            for r in stride(from: CGFloat(12), through: min(120, w * 0.14), by: 6) {
                rings.appendOval(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            }
            blue.setStroke()
            rings.lineWidth = 1.25
            rings.stroke()
            accent.setFill()
            NSBezierPath(ovalIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)).fill()
        }

        let size = min(154, w / 4.9, h / 2.2)
        let type = NSFont.systemFont(ofSize: size, weight: .bold)
        let word = NSAttributedString(string: "Prism", attributes: [
            .font: type, .foregroundColor: ink, .kern: -size * 0.055
        ])
        word.draw(at: CGPoint(x: cx - word.size().width / 2, y: cy - word.size().height / 2))

        let span = min(w * 0.20, 180)
        for sign: CGFloat in [-1, 1] {
            for i in -20...20 {
                let length: CGFloat = i % 5 == 0 ? 14 : 6
                let x = cx + CGFloat(i) * span / 20
                let y = cy + sign * (h * 0.34 - length / 2)
                (i == 0 ? accent : ink).setFill()
                CGRect(x: x - 1, y: y - length / 2, width: 2, height: length).fill()
            }
        }
        for corner in [CGPoint(x: 24, y: 24), CGPoint(x: 24, y: h - 24),
                       CGPoint(x: w - 24, y: 24), CGPoint(x: w - 24, y: h - 24)] {
            ink.setFill()
            CGRect(x: corner.x - 6, y: corner.y - 0.5, width: 12, height: 1).fill()
            CGRect(x: corner.x - 0.5, y: corner.y - 6, width: 1, height: 12).fill()
        }
    }
}
