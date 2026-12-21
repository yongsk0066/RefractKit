import Foundation

/// Error statistics for the component of displacement that a scalar potential
/// can represent. RMS uses edge weights. The percentile is the nearest rank
/// over absolute edge errors. All three errors are in points.
public struct DisplacementFit: Sendable {
    public let field: OpticalField
    public let rms, p95, maximum: Double
    public let coveredArea: Double
    public let edges, components, isolatedSamples, iterations: Int
    /// Residual of the linear equations after normalizing each connected
    /// component by its largest edge confidence.
    public let residualNorm: Double
}

extension Lens {
    /// Fits a gradient to source offsets, measured in points from the output
    /// sample center. Each edge targets the mean of the endpoint offsets along its axis.
    /// Its weight is the lesser endpoint confidence. Zero coverage cuts an edge.
    /// A common positive factor on the confidences does not affect the fit.
    /// Each connected component starts at zero at its lowest, leftmost sample.
    ///
    /// A field with curl can have a nonzero fit error even if the solver converges.
    /// Edge weights, normalized per component and divided by spacing squared,
    /// must remain positive and finite. Very weak connections can make the
    /// potential more sensitive than the residual suggests.
    public static func fit(side: Int, spacing: Double = 1, offsets: [SIMD2<Double>],
                           coverage: [Double], confidence: [Double]? = nil,
                           iterationLimit: Int? = nil) throws -> DisplacementFit {
        let count = try checkedArea(side)
        try checkCount("offsets", offsets.count, count)
        try checkCoverage(coverage, count: count)
        if let confidence { try checkCount("confidence", confidence.count, count) }
        let limit = iterationLimit ?? count * 4
        let scale = 1 / spacing
        guard limit >= 0, spacing.isFinite, spacing > 0, (spacing * spacing).isFinite,
              scale.isFinite, (scale * scale).isFinite else {
            throw RefractionError.invalidParameter("spacing or iterationLimit")
        }
        var weights = [Double](repeating: 0, count: count)
        var reference = 0.0
        var uniform = true
        var active = 0
        var peak = 0.0
        for i in 0..<count {
            let w = confidence?[i] ?? 1
            guard w.isFinite, w >= 0 else { throw RefractionError.invalidSample("confidence", index: i) }
            guard offsets[i].x.isFinite, offsets[i].y.isFinite else {
                throw RefractionError.invalidSample("offsets", index: i)
            }
            if coverage[i] > 0 && w > 0 {
                weights[i] = w
                peak = max(peak, abs(offsets[i].x), abs(offsets[i].y))
                if reference == 0 { reference = w }
                if reference != w { uniform = false }
                active += 1
            }
        }
        guard coverage.contains(where: { $0 > 0 }) else { throw RefractionError.emptyDomain }

        // CG rescales the residual, but cannot recover a nonzero load
        // that already rounded to zero in the incidence matrix. Work in
        // grid units for extreme pitches and lift tiny displacements by
        // an exact power of two before averaging either pair of samples.
        let units = FitUnits(spacing: spacing, peak: peak)
        let measured = units.adjust(offsets, weights: weights)
        let pitch = units.pitch
        let inverse = 1 / pitch
        var system = GradientSystem(count: count)
        // Keep the sparse graph for uneven weights and sparse domains.
        if uniform && active * 4 >= count && count >= 64 {
            system.grid = UniformStencil(side: side, scale: inverse)
        } else {
            system.edges.reserveCapacity(2 * active)
        }
        for i in 0..<count where weights[i] > 0 {
            if i % side < side - 1 {
                system.add(i, i + 1, weights, measured, axis: 0, scale: inverse)
            }
            // The next row is below us. Orient this edge upward.
            if i >= side { system.add(i, i - side, weights, measured, axis: 1, scale: inverse) }
        }
        let largest = system.grid != nil ? reference :
            try system.assemble(scale: inverse, physical: scale, peaks: &weights)
        let areas = system.pinComponents(side: side, coverage: coverage)
        let solution: (values: [Double], iterations: Int, norm: Double)
        do {
            solution = try system.solve(limit: limit, spacing: pitch)
        } catch RefractionError.didNotConverge(let count, let norm) {
            throw RefractionError.didNotConverge(iterations: count, residual: units.load(norm))
        }
        let potential = units.restore(solution.values)
        let field = try OpticalField(side: side, spacing: spacing, potential: potential, coverage: coverage)
        var errors = [Double]()
        errors.reserveCapacity(system.grid?.count ?? system.edges.count)
        var errorNorm = 0.0
        let rootWeight = sqrt(largest)
        var weight = 0.0
        system.visitEdges(offsets: measured, weight: largest) { e in
            let error = abs((potential[e.j] - potential[e.i]) * scale - units.target(e.target))
            errors.append(error)
            // Taking both roots before division retains contributions even
            // when the full weight ratio underflows between islands.
            let ratio = sqrt(e.weight) / rootWeight
            errorNorm = hypot(errorNorm, ratio * error)
            weight += ratio * ratio
        }
        errors.sort()
        let area = coverage.reduce(0, +) * spacing * spacing
        guard errorNorm.isFinite, area.isFinite, weight.isFinite else {
            throw RefractionError.invalidParameter("fit range")
        }
        return DisplacementFit(field: field, rms: weight > 0 ? errorNorm / sqrt(weight) : 0,
            p95: errors.isEmpty ? 0 : errors[(95 * errors.count - 1) / 100],
            maximum: errors.last ?? 0, coveredArea: area, edges: errors.count,
            components: areas.connected, isolatedSamples: areas.isolated,
            iterations: solution.iterations, residualNorm: units.load(solution.norm))
    }
}

// Keep dimensional conversion out of the iteration and matrix kernels.
private struct FitUnits {
    let pitch, length: Double
    let lifted: Bool

    init(spacing: Double, peak: Double) {
        lifted = peak != 0 && peak < 0x1p-512
        let rescale = spacing < 0x1p-320 || spacing > 0x1p320
        pitch = rescale ? 1 : spacing
        length = rescale ? spacing : 1
    }

    func adjust(_ offsets: [SIMD2<Double>], weights: [Double]) -> [SIMD2<Double>] {
        if !lifted { return offsets }
        return offsets.indices.map { weights[$0] == 0 ? .zero : offsets[$0] * 0x1p512 }
    }

    func target(_ value: Double) -> Double { lifted ? value * 0x1p-512 : value }

    func load(_ norm: Double) -> Double {
        if length == 1 { return target(norm) }
        // Applying the physical scale first or last can lose range.
        guard norm != 0, norm.isFinite else { return norm }
        return Double(sign: .plus, exponent: norm.exponent - length.exponent - (lifted ? 512 : 0),
                      significand: norm.significand / length.significand)
    }

    func restore(_ values: [Double]) -> [Double] {
        if !lifted && length == 1 { return values }
        return values.map { v in
            if !lifted { return length * v }
            if length == 1 || v == 0 || !v.isFinite { return target(v) }
            return Double(sign: v.sign, exponent: v.exponent + length.exponent - 512,
                          significand: v.significand * length.significand)
        }
    }
}

private struct GradientSystem {
    struct Edge {
        let i, j: Int
        let target, weight: Double
        var conductance = 0.0
    }
    var grid: UniformStencil?
    var edges = [Edge]()
    var rhs: [Double]
    var diagonal: [Double]
    var parent: [Int]
    var pins = [Int]()
    var needsTree = false

    // The uniform graph has no stored edge list. Recreate the targets
    // once when reporting errors, in the same order used by assembly.
    func visitEdges(offsets: [SIMD2<Double>], weight: Double, _ body: (Edge) -> Void) {
        guard let grid else {
            for e in edges { body(e) }
            return
        }
        for (i, mask) in grid.neighbors.enumerated() {
            if mask & UniformStencil.right != 0 {
                let x = offsets[i].x * 0.5 + offsets[i + 1].x * 0.5
                body(Edge(i: i, j: i + 1, target: x, weight: weight))
            }
            if mask & UniformStencil.up != 0 {
                let j = i - grid.side
                let y = offsets[i].y * 0.5 + offsets[j].y * 0.5
                body(Edge(i: i, j: j, target: y, weight: weight))
            }
        }
    }

    init(count: Int) {
        rhs = [Double](repeating: 0, count: count)
        diagonal = rhs
        parent = Array(0..<count)
    }

    mutating func root(_ index: Int) -> Int {
        var i = index
        while parent[i] != i {
            parent[i] = parent[parent[i]]
            i = parent[i]
        }
        return i
    }

    mutating func add(_ i: Int, _ j: Int, _ weights: [Double], _ offsets: [SIMD2<Double>],
                      axis: Int, scale: Double) {
        let weight = min(weights[i], weights[j])
        guard weight > 0 else { return }
        let target = offsets[i][axis] * 0.5 + offsets[j][axis] * 0.5
        // All positive confidences are identical in the stencil path.
        // Dividing by the component maximum therefore gives exactly one.
        if grid != nil {
            grid?.connect(i, j, axis: axis)
            let value = scale * target
            let w = scale * scale
            rhs[i] -= value
            rhs[j] += value
            diagonal[i] += w
            diagonal[j] += w
        } else {
            edges.append(Edge(i: i, j: j, target: target, weight: weight))
        }
        let a = root(i)
        let b = root(j)
        if a != b { parent[b] = a }
    }

    // Ignore isolated vertices when choosing a scale. Reuse the sample weights
    // as scratch now that every edge has its original confidence.
    mutating func assemble(scale: Double, physical: Double, peaks: inout [Double]) throws -> Double {
        for i in peaks.indices { peaks[i] = 0 }
        var largest = 0.0
        for edge in edges {
            let component = root(edge.i)
            peaks[component] = max(peaks[component], edge.weight)
            largest = max(largest, edge.weight)
        }
        for k in edges.indices {
            let e = edges[k]
            let w = e.weight / peaks[root(e.i)]
            let conductance = w * scale * scale
            let physicalWeight = w * physical * physical
            guard physicalWeight.isFinite, physicalWeight > 0 else {
                throw RefractionError.invalidParameter("weight range")
            }
            if w <= 1e-3 { needsTree = true }
            edges[k].conductance = conductance
            let value = w * scale * e.target
            rhs[e.i] -= value
            rhs[e.j] += value
            diagonal[e.i] += conductance
            diagonal[e.j] += conductance
        }
        return largest
    }

    mutating func pinComponents(side: Int, coverage: [Double]) -> (connected: Int, isolated: Int) {
        var seen = Set<Int>()
        var isolated = 0
        for y in (0..<side).reversed() {
            for i in y * side..<(y + 1) * side where coverage[i] > 0 {
                if diagonal[i] == 0 {
                    isolated += 1
                } else if seen.insert(root(i)).inserted {
                    pins.append(i)
                    rhs[i] = 0
                }
            }
        }
        return (pins.count, isolated)
    }

    // Evaluate BᵀWB without storing the matrix or allocating a new workspace.
    func apply(_ x: [Double], to result: inout [Double]) {
        if let grid {
            grid.apply(x, to: &result)
        } else {
            for i in x.indices { result[i] = 0 }
            for e in edges {
                let change = (x[e.j] - x[e.i]) * e.conductance
                result[e.i] -= change
                result[e.j] += change
            }
        }
        for i in pins { result[i] = 0 }
    }

    func solve(limit: Int, spacing: Double) throws -> (values: [Double], iterations: Int, norm: Double) {
        guard diagonal.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite) else {
            throw RefractionError.invalidParameter("weights")
        }
        let original = rhs.reduce(0.0) { hypot($0, $1) }
        // Check the equations on the actual grid. The residual in the
        // merge basis alone can give too much slack to a weak bridge.
        var product = [Double](repeating: 0, count: rhs.count)
        let rootDegree = needsTree ? sqrt(diagonal.max() ?? 0) : 0
        var norm = 0.0
        var gridAccepted = false
        func acceptable(_ values: [Double]) -> Bool {
            apply(values, to: &product)
            norm = 0
            for i in rhs.indices { norm = hypot(norm, rhs[i] - product[i]) }
            var budget = 1e-8 * original
            if needsTree, norm > budget {
                // Bound the weighted incidence matrix by sqrt(2 max D)
                // and the energy by 2 xᵀDx. Unlike max(D) ||x|| this
                // discounts huge offsets on weakly attached leaves.
                var magnitude = 0.0
                for i in values.indices {
                    magnitude = hypot(magnitude, sqrt(diagonal[i]) * values[i])
                }
                // With a nearly disconnected column, the original load
                // can be smaller than grid roundoff. Check translation
                // and individual branch differences in the tree basis.
                budget = max(budget, 8 * Double.ulpOfOne * rootDegree * magnitude)
            }
            gridAccepted = norm.isFinite && budget.isFinite && norm <= budget
            return gridAccepted
        }

        let solution: (values: [Double], iterations: Int, converged: Bool)
        if needsTree {
            solution = try TreeBasis(count: rhs.count, edges: edges)
                .solve(edges: edges, pins: pins, spacing: spacing, limit: limit, accept: acceptable)
        } else {
            solution = try conjugateGradient(rhs: rhs, diagonal: diagonal, limit: limit, apply: apply)
            _ = acceptable(solution.values)
        }
        guard solution.converged, gridAccepted else {
            throw RefractionError.didNotConverge(iterations: solution.iterations, residual: norm)
        }
        return (solution.values, solution.iterations, norm)
    }
}

// A bridge can be the only constraint on the offset of a whole island.
// Computing that constraint by summing vertex residuals loses the bridge
// when the internal forces are much larger. Instead, use the offsets between
// merged groups as coordinates. Internal edges cancel before any arithmetic.
private struct TreeBasis {
    typealias Edge = GradientSystem.Edge
    let parent, rank, order: [Int]
    let weight: [Double]

    init(count: Int, edges: [Edge]) {
        var parent = Array(0..<count)
        var sizes = [Int](repeating: 1, count: count)
        var rank = [Int](repeating: .max, count: count)
        var order = [Int]()
        order.reserveCapacity(min(count, edges.count))
        var weight = [Double](repeating: 0, count: count)
        func root(_ index: Int) -> Int {
            var i = index
            while parent[i] != i { i = parent[i] }
            return i
        }

        // Always attach the smaller group. Paths are at most log2(count)
        // steps long. Keep those paths intact for the change of basis.
        for k in edges.indices.sorted(by: { edges[$0].weight > edges[$1].weight }) {
            let edge = edges[k]
            var a = root(edge.i)
            var b = root(edge.j)
            if a == b { continue }
            if sizes[a] > sizes[b] { swap(&a, &b) }
            parent[a] = b
            sizes[b] += sizes[a]
            rank[a] = order.count
            order.append(a)
            weight[a] = edge.conductance
        }
        self.parent = parent
        self.rank = rank
        self.order = order
        self.weight = weight
    }

    // For an edge i → j visit only the group offsets in j minus i.
    // Every traversed group merged at least as strongly as this edge.
    // Divide each equation by its own merge weight, a ratio at most one.
    private func visit(_ e: Edge, _ add: (Int, Double) -> Void) {
        var i = e.i, j = e.j
        while i != j {
            if rank[i] < rank[j] {
                add(i, -e.conductance / weight[i])
                i = parent[i]
            } else {
                add(j, e.conductance / weight[j])
                j = parent[j]
            }
        }
    }

    func solve(edges: [Edge], pins: [Int], spacing: Double, limit: Int,
               accept: ([Double]) -> Bool) throws
        -> (values: [Double], iterations: Int, converged: Bool) {
        var diagonal = [Double](repeating: 0, count: parent.count)
        var rhs = diagonal
        var heights = diagonal
        // Every edge on a branch attached to the graph at just one
        // vertex can match its own target exactly. Peel the whole branch
        // before forming the loads. This prevents a huge displacement
        // at a weak tip from setting the tolerance for an ordinary cycle.
        var degree = [UInt8](repeating: 0, count: parent.count)
        var incident = [Int](repeating: 0, count: parent.count)
        for (k, edge) in edges.enumerated() {
            degree[edge.i] += 1
            degree[edge.j] += 1
            incident[edge.i] ^= k
            incident[edge.j] ^= k
        }
        var branches = [(index: Int, neighbor: Int, difference: Double)]()
        if limit > 0 {
            for start in degree.indices where degree[start] == 1 {
                var i = start
                while degree[i] == 1 {
                    // XOR of the remaining indices identifies the sole edge.
                    let k = incident[i]
                    let e = edges[k]
                    let j = e.i == i ? e.j : e.i
                    branches.append((i, j, e.i == i ? -e.target : e.target))
                    degree[i] = 0
                    degree[j] -= 1
                    incident[j] ^= k
                    i = j
                }
            }
        }
        for e in edges {
            let target = degree[e.i] == 0 || degree[e.j] == 0 ? 0 : e.target
            visit(e) { i, ratio in
                diagonal[i] += abs(ratio)
                rhs[i] += ratio * target
            }
        }
        func integrate(_ q: [Double]) {
            for i in order.reversed() { heights[i] = heights[parent[i]] + q[i] }
        }
        // Restore the public pins before testing convergence. A group
        // root may differ from its component's designated grid pin.
        var references = [Double](repeating: 0, count: parent.count)
        func checkGrid(_ q: [Double], factor: Double) -> Bool {
            integrate(q)
            for pin in pins {
                var i = pin
                while parent[i] != i { i = parent[i] }
                references[i] = heights[pin]
            }
            for i in order.reversed() { references[i] = references[parent[i]] }
            for i in heights.indices { references[i] = (heights[i] - references[i]) * factor * spacing }
            var keptDifferences = true
            if !branches.isEmpty {
                // Translate first so a large group offset does not erase
                // small differences on the recovered branch. A pin can
                // itself be on a branch, so restore the gauge once more.
                for b in branches.reversed() {
                    references[b.index] = references[b.neighbor] + b.difference * spacing
                }
                for pin in pins {
                    var i = pin
                    while parent[i] != i { i = parent[i] }
                    heights[i] = references[pin]
                }
                for i in order.reversed() { heights[i] = heights[parent[i]] }
                // A pin on a peeled branch can require a second translation.
                // Compare local differences before and after it. A large
                // distant load can hide loss in the global equation norm.
                // A computed zero on a cycle can carry the roundoff of
                // adjacent samples. Estimate it before the translation,
                // excluding the very branch that introduced the offset.
                var rounding = [Double]()
                if pins.contains(where: { references[$0] != 0 }) {
                    rounding = Array(repeating: 0.0, count: parent.count)
                    for e in edges where degree[e.i] > 0 && degree[e.j] > 0 {
                        let ulp = max(references[e.i].ulp, references[e.j].ulp)
                        rounding[e.i] = max(rounding[e.i], ulp)
                        rounding[e.j] = max(rounding[e.j], ulp)
                    }
                }
                for e in edges where heights[e.i] != 0 && degree[e.i] > 0 && degree[e.j] > 0 {
                    let a = references[e.i], b = references[e.j]
                    let shifted = (b - heights[e.j]) - (a - heights[e.i])
                    let before = b - a
                    let tolerance = max(1e-8 * abs(before), 8 * max(rounding[e.i], rounding[e.j]))
                    if abs(shifted - before) > tolerance {
                        keptDifferences = false
                        break
                    }
                }
                for i in heights.indices { references[i] -= heights[i] }
                // A difference can disappear during back substitution,
                // even when the component pin never moves. Unlike a cycle,
                // each peeled edge has an independent, known target.
                for branch in branches {
                    let expected = branch.difference * spacing
                    let actual = references[branch.index] - references[branch.neighbor]
                    let tolerance = max(1e-8 * abs(expected), 8 * expected.ulp)
                    if !actual.isFinite || !expected.isFinite
                        || (actual == 0 && branch.difference != 0)
                        || abs(actual - expected) > tolerance {
                        keptDifferences = false
                        break
                    }
                }
                for pin in pins {
                    var i = pin
                    while parent[i] != i { i = parent[i] }
                    heights[i] = 0
                }
            }
            return accept(references) && keptDifferences
        }

        let result = try conjugateGradient(rhs: rhs, diagonal: diagonal, mass: weight, limit: limit,
                                           accept: checkGrid) { q, out in
            integrate(q)
            for i in out.indices { out[i] = 0 }
            for e in edges {
                let change = heights[e.j] - heights[e.i]
                visit(e) { i, ratio in out[i] += ratio * change }
            }
        }
        if !result.converged {
            // Even on failure, report the residual in the caller's grid units.
            _ = checkGrid(result.values, factor: 1)
        }
        return (references, result.iterations, result.converged)
    }
}

// The tree equations are symmetric in the merge-weight inner product.
// The ordinary grid uses the Euclidean inner product and no extra storage.
private func conjugateGradient(rhs: [Double], diagonal: [Double], mass: [Double]? = nil,
                               limit: Int, accept: ([Double], Double) -> Bool = { _, _ in true },
                               apply: ([Double], inout [Double]) -> Void) throws
    -> (values: [Double], iterations: Int, converged: Bool) {
    // Bound the product range before squaring the residual. Work in the
    // scaled units until the final solution or error leaves the solver.
    let peak = rhs.reduce(0.0) { max($0, abs($1)) }
    let factor = peak > 0 && (peak < 1e-60 || peak > 1e60) ? peak : 1
    let rhs = factor == 1 ? rhs : rhs.map { $0 / factor }
    let largestMass = mass?.max() ?? 1
    func dot(_ a: [Double], _ b: [Double], upTo ceiling: Double = .infinity) -> Double {
        var sum = 0.0
        if let mass {
            // One common factor cancels in both CG ratios. Recompute it
            // on restart so very weak active edges still contribute.
            let divisor = min(largestMass, ceiling)
            for i in a.indices where mass[i] <= ceiling {
                sum += a[i] * (mass[i] / divisor) * b[i]
            }
        } else {
            for i in a.indices { sum += a[i] * b[i] }
        }
        return sum
    }

    var x = [Double](repeating: 0, count: rhs.count)
    var residual = rhs
    var preconditioned = x
    var direction = x
    var product = x
    let norm = sqrt(dot(rhs, rhs))
    guard norm.isFinite else { throw RefractionError.invalidParameter("fit range") }
    // Use the same inner product for the initial norm and residual.
    // An unweighted peak can belong to an arbitrarily weak edge.
    let tolerance = 1e-10 * norm
    var iterations = 0
    var last = 0.0

    func refresh() {
        apply(x, &product)
        for i in x.indices { residual[i] = rhs[i] - product[i] }
    }
    func precondition() -> Double {
        var maximum = 0.0
        for i in x.indices where diagonal[i] > 0 {
            preconditioned[i] = residual[i] / diagonal[i]
            maximum = max(maximum, abs(preconditioned[i]))
        }
        return maximum
    }
    var correction = precondition()
    let localTolerance = 1e-10 * correction
    // Retain a roundoff allowance for cancellation within a group.
    // Compare loads in units of the strongest merge. A residual whose
    // square underflows cannot drive another conjugate-gradient step.
    var precision = 0.0
    if let mass {
        for i in rhs.indices where mass[i] > 0 {
            precision = max(precision, abs(rhs[i]) * (mass[i] / largestMass))
        }
        precision = max(32 * precision.ulp, Double.leastNonzeroMagnitude.squareRoot())
    }
    // Also check the active tree coordinates independently. Neither the
    // global peak nor the mass norm alone protects a small, strong island
    // beside an extremely large, low-confidence measurement.
    func unresolved(_ i: Int) -> Bool {
        let step = abs(preconditioned[i])
        if step > localTolerance { return true }
        guard mass != nil, diagonal[i] > 0 else { return false }
        let scale = max(abs(x[i]), abs(rhs[i]) / diagonal[i])
        return step > max(1e-10 * scale, precision)
    }
    func smallEnough(_ correction: Double) -> Bool {
        correction <= localTolerance && (mass == nil || !x.indices.contains(where: unresolved))
    }
    var ceiling = Double.infinity
    while true {
        // A small tree residual can still fail the independent grid
        // check. Preserve conjugacy in that case. Restarting each step
        // can exhaust the iteration budget along a weak column.
        if smallEnough(correction), sqrt(dot(residual, residual)) <= tolerance, accept(x, factor) {
            refresh()
            correction = precondition()
            if smallEnough(correction), sqrt(dot(residual, residual)) <= tolerance {
                if factor != 1 {
                    for i in x.indices { x[i] *= factor }
                }
                return (x, iterations, true)
            }
            last = 0
            ceiling = .infinity
        }
        guard iterations < limit else { break }
        if let mass, sqrt(dot(residual, residual)) <= tolerance, !smallEnough(correction) {
            // Roundoff in a converged strong region can swamp every weak
            // equation in the dot products. Hold the stronger coordinates
            // fixed for this correction. Restart on a change of subspace.
            var largest = 0.0
            for i in x.indices where unresolved(i) {
                largest = max(largest, mass[i])
            }
            if largest != ceiling {
                last = 0
                ceiling = largest
            }
            for i in x.indices where mass[i] > ceiling { preconditioned[i] = 0 }
        } else if ceiling.isFinite {
            last = 0
            ceiling = .infinity
        }
        let rho = dot(residual, preconditioned, upTo: ceiling)
        let beta = last == 0 ? 0 : rho / last
        for i in x.indices { direction[i] = preconditioned[i] + beta * direction[i] }
        apply(direction, &product)
        let denominator = dot(direction, product, upTo: ceiling)
        guard rho > 0, denominator > 0, denominator.isFinite, rho.isFinite else { break }
        let alpha = rho / denominator
        // Apply the diagonal preconditioner while the new residual
        // is hot. A full residual refresh still redoes this calculation.
        correction = 0
        for i in x.indices {
            x[i] += alpha * direction[i]
            residual[i] -= alpha * product[i]
            if diagonal[i] > 0 {
                let d = residual[i] / diagonal[i]
                preconditioned[i] = d
                correction = max(correction, abs(d))
            }
        }
        iterations += 1
        last = rho
    }
    if factor != 1 {
        for i in x.indices { x[i] *= factor }
    }
    return (x, iterations, false)
}
