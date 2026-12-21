import AppKit
import RefractKit

/// A ticket belongs to one attachment. Detaching closes both the visible
/// exposure and the right of an earlier request to install a new one.
@MainActor
final class LensHost {
    let view = RefractionView(frame: .zero)
    private(set) var generation: UInt64 = 0

    func detach() {
        generation &+= 1
        view.clear()
    }

    @discardableResult
    func install(_ field: EncodedField, ticket: UInt64) throws -> Bool {
        guard ticket == generation else { return false }
        try view.display(field)
        return true
    }

    /// The panel can straddle two displays. Its backing scale is valid
    /// only on the screen that AppKit selected for that panel.
    static func fits(_ origin: CGPoint, side: CGFloat, panel: CGRect, display: CGRect) -> Bool {
        let square = CGRect(x: panel.minX + origin.x, y: panel.minY + origin.y, width: side, height: side)
        return side > 0 && panel.contains(square) && display.contains(square)
    }

    static func origin(center: CGPoint, bounds: CGRect, side: CGFloat) -> CGPoint? {
        guard center.x.isFinite, center.y.isFinite, side > 0, side <= min(bounds.width, bounds.height) else { return nil }
        return CGPoint(x: min(max(center.x - side / 2, bounds.minX), bounds.maxX - side),
                       y: min(max(center.y - side / 2, bounds.minY), bounds.maxY - side))
    }
}
