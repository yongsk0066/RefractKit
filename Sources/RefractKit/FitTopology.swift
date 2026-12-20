import Foundation

/// Line integrals of the requested offsets around independent bounded faces.
/// Absolute integrals use square points. Dividing by the walked perimeter
/// gives a mean tangential offset in points.
public struct Circulation: Sendable {
    public let integral: ErrorSummary
    public let perUnitLength: ErrorSummary
}

/// The graph includes samples with positive coverage and positive confidence.
/// A component of one vertex counts as a component and as an isolated sample.
public struct FitTopology: Sendable {
    public let vertices, edges, components, isolated, cells, holes: Int
    public var independentCycles: Int { edges - vertices + components }
    public let cellCirculation, holeCirculation: Circulation?
}

private struct Loops {
    var area = [Double]()
    var normalized = [Double]()

    mutating func append(_ integral: Double, length: Double) {
        area.append(abs(integral))
        normalized.append(abs(integral) / length)
    }

    func summary() throws -> Circulation? {
        guard let integral = try ErrorSummary(area), let perUnitLength = try ErrorSummary(normalized) else {
            return nil
        }
        return Circulation(integral: integral, perUnitLength: perUnitLength)
    }
}

// Walk each directed edge once. Keep the face to the left, turning back
// on a dead end. A bridge occurs twice with opposite signs. The unbounded
// walk of each component has nonpositive signed area in y-up coordinates.
struct FaceWalk {
    let grid: FieldGrid
    let offsets: [SIMD2<Double>]
    let valid: [Bool]

    private func neighbor(_ i: Int, _ direction: Int) -> Int? {
        let n = grid.side
        let j: Int
        switch direction {
        case 0: guard i % n < n - 1 else { return nil }; j = i + 1
        case 1: guard i >= n else { return nil }; j = i - n
        case 2: guard i % n > 0 else { return nil }; j = i - 1
        default: guard i < valid.count - n else { return nil }; j = i + n
        }
        return valid[j] ? j : nil
    }

    func analyze() throws -> FitTopology {
        var seen = [UInt8](repeating: 0, count: valid.count)
        var vertices = 0, isolated = 0, edges = 0
        var cells = Loops(), holes = Loops()
        for start in valid.indices where valid[start] {
            vertices += 1
            var neighbors = 0
            for d in 0..<4 {
                guard let first = neighbor(start, d) else { continue }
                neighbors += 1
                if d < 2 { edges += 1 }
                if seen[start] & (1 << d) != 0 { continue }
                var i = start, j = first, direction = d, area = 0, steps = 0
                var integral = 0.0, correction = 0.0
                repeat {
                    seen[i] |= 1 << direction
                    let axis = direction & 1
                    let sign = direction < 2 ? 1 : -1
                    // Green's formula on the unit lattice, using only vertical steps.
                    if axis == 1 { area += (i % grid.side) * sign }
                    steps += 1
                    let target = 0.5 * offsets[i][axis] + 0.5 * offsets[j][axis]
                    let delta = Double(sign) * target * grid.spacing - correction
                    let next = integral + delta
                    correction = (next - integral) - delta
                    integral = next
                    i = j
                    var turn = (direction + 1) & 3
                    while neighbor(i, turn) == nil { turn = (turn + 3) & 3 }
                    direction = turn
                    // The reverse of the incoming edge always exists.
                    j = neighbor(i, direction)!
                } while i != start || direction != d
                guard area > 0 else { continue }
                let length = Double(steps) * grid.spacing
                guard length.isFinite, length > 0, integral.isFinite else {
                    throw RefractionError.invalidParameter("circulation range")
                }
                if steps == 4 { cells.append(integral, length: length) }
                else { holes.append(integral, length: length) }
            }
            if neighbors == 0 { isolated += 1 }
        }
        let faces = cells.area.count + holes.area.count
        return try FitTopology(vertices: vertices, edges: edges, components: vertices - edges + faces,
                               isolated: isolated, cells: cells.area.count, holes: holes.area.count,
                               cellCirculation: cells.summary(), holeCirculation: holes.summary())
    }
}
