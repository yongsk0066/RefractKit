import Foundation

/// Normalized chart coordinates. Each sample uses elapsed seconds, independent
/// of display frequency or dropped callbacks. Join from the last drag location.
struct Sweep {
    let origin: CGPoint
    let start: TimeInterval

    func position(at timestamp: TimeInterval) -> CGPoint {
        let t = max(0, timestamp - start)
        let phase = t * .pi / 3
        let x = 0.5 + 0.335 * sin(phase)
        let y = 0.5 + 0.13 * sin(2 * phase)
        let u = min(1, t / 0.80)
        let w = u * u * u * (10 + u * (-15 + 6 * u))
        return CGPoint(x: origin.x + (x - origin.x) * w, y: origin.y + (y - origin.y) * w)
    }
}
