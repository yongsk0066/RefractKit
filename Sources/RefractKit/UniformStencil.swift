// One byte per vertex for equal-confidence fits. Each bit records
// an incident edge. Holes, zero confidence and isolated sites stay
// disconnected. Visit neighbors in the original edge reduction order.
struct UniformStencil {
    // The low bits store left, right, up and down, in that order.
    // A complete stencil cannot include the outer row or column.
    static let left: UInt8 = 1
    static let right: UInt8 = 2
    static let up: UInt8 = 4
    static let down: UInt8 = 8

    let side: Int
    let conductance: Double
    private(set) var neighbors: [UInt8]
    private(set) var count = 0

    init(side: Int, scale: Double) {
        self.side = side
        conductance = scale * scale
        neighbors = [UInt8](repeating: 0, count: side * side)
    }

    mutating func connect(_ i: Int, _ j: Int, axis: Int) {
        assert(axis == 0 ? (j == i + 1 && j % side != 0) : (axis == 1 && j == i - side))
        neighbors[i] |= axis == 0 ? Self.right : Self.up
        neighbors[j] |= axis == 0 ? Self.left : Self.down
        count += 1
    }

    func apply(_ x: [Double], to result: inout [Double]) {
        precondition(x.count == neighbors.count && result.count == neighbors.count)
        let c = conductance
        x.withUnsafeBytes { samples in
            result.withUnsafeMutableBytes { output in
                neighbors.withUnsafeBytes { masks in
                    typealias Quad = SIMD4<Double>
                    let stride = MemoryLayout<Double>.stride
                    @inline(__always) func read(_ i: Int) -> Quad {
                        samples.loadUnaligned(fromByteOffset: i * stride, as: Quad.self)
                    }
                    @inline(__always) func sample(_ i: Int) -> Double {
                        samples.loadUnaligned(fromByteOffset: i * stride, as: Double.self)
                    }
                    var i = 0
                    while i < x.count {
                        // All four vertices have four neighbors. In particular
                        // both adjacent rows exist, and the block fits the row.
                        // Consecutive storage can have any SIMD alignment.
                        if i <= x.count - 4,
                           masks.loadUnaligned(fromByteOffset: i, as: UInt32.self) == 0x0f0f0f0f {
                            let v = read(i)
                            var a = Quad.zero
                            a += (v - read(i - 1)) * c
                            a -= (read(i + 1) - v) * c
                            a -= (read(i - side) - v) * c
                            a += (v - read(i + side)) * c
                            output.storeBytes(of: a, toByteOffset: i * stride, as: Quad.self)
                            i += 4
                        } else {
                            let bits = masks[i]
                            let v = sample(i)
                            var a = 0.0
                            if bits & Self.left != 0 { a += (v - sample(i - 1)) * c }
                            if bits & Self.right != 0 { a -= (sample(i + 1) - v) * c }
                            if bits & Self.up != 0 { a -= (sample(i - side) - v) * c }
                            if bits & Self.down != 0 { a += (v - sample(i + side)) * c }
                            output.storeBytes(of: a, toByteOffset: i * stride, as: Double.self)
                            i += 1
                        }
                    }
                }
            }
        }
    }
}
