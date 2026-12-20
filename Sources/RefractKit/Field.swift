/// A rejected input, an unavailable host, or a failed numerical solve.
public enum RefractionError: Error, Sendable, Equatable {
    case invalidDimension
    case invalidParameter(String)
    case wrongCount(String, expected: Int, actual: Int)
    case invalidSample(String, index: Int)
    case emptyDomain
    case outsideRange(index: Int)
    case excessiveGradient(index: Int)
    /// The residual is the norm of the normalized, pinned grid equations.
    case didNotConverge(iterations: Int, residual: Double)
    case invalidImage
    case unsupportedLayout
    case disabled(Availability.Reason)
    case allocation
    case filter
    case detached
}

/// Physical dimensions of a square surface in an unflipped AppKit host.
public struct SurfaceSpec: Equatable, Sendable {
    /// The calibration includes sRGB transfer functions and the mask orientation.
    public static let profileVersion = EncodingProfile.v1.rawValue
    public let side: Int
    public let backingScale: Int

    public init(side: Int, backingScale: Int) throws {
        _ = try checkedArea(side)
        guard backingScale == 1 || backingScale == 2 else {
            throw RefractionError.unsupportedLayout
        }
        self.side = side
        self.backingScale = backingScale
    }
}

/// Both rasters use row-major order, starting at the top left. Their pitches
/// can differ. A PNG carries alpha directly and an R8 sample denotes coverage.
public struct FieldLayout: Sendable, Equatable {
    public enum Format: Sendable {
        case rgba8, bgra8, pngAlpha, r8
    }

    public let mapWidth: Int
    public let mapBytesPerRow: Int
    public let mapFormat: Format
    public let maskWidth: Int
    public let maskBytesPerRow: Int
    public let maskFormat: Format

    package init(mapWidth: Int, mapBytesPerRow: Int, mapFormat: Format,
                 maskWidth: Int, maskBytesPerRow: Int, maskFormat: Format) {
        self.mapWidth = mapWidth
        self.mapBytesPerRow = mapBytesPerRow
        self.mapFormat = mapFormat
        self.maskWidth = maskWidth
        self.maskBytesPerRow = maskBytesPerRow
        self.maskFormat = maskFormat
    }
}

// Check before squaring, doubling a mask edge or allocating a solver workspace.
package func checkedArea(_ side: Int) throws -> Int {
    guard (1...4096).contains(side) else { throw RefractionError.invalidDimension }
    return side * side
}

func checkCount(_ name: String, _ count: Int, _ expected: Int) throws {
    guard count == expected else {
        throw RefractionError.wrongCount(name, expected: expected, actual: count)
    }
}

func checkCoverage(_ coverage: [Double], count: Int) throws {
    try checkCount("coverage", coverage.count, count)
    for (index, value) in coverage.enumerated() where !value.isFinite || !(0...1).contains(value) {
        throw RefractionError.invalidSample("coverage", index: index)
    }
}

/// A scalar potential in square points and a coverage value in 0...1 at every
/// grid point. Rows start at the top. x increases rightward and y upward.
/// The distance between adjacent samples is measured in points.
public struct OpticalField: Sendable {
    public let side: Int
    public let spacing: Double
    public let potential: [Double]
    public let coverage: [Double]

    public init(side: Int, spacing: Double = 1, potential: [Double], coverage: [Double]) throws {
        let count = try checkedArea(side)
        guard spacing.isFinite, spacing > 0, (Double(side) * spacing).isFinite else {
            throw RefractionError.invalidParameter("spacing")
        }
        try checkCount("potential", potential.count, count)
        try checkCoverage(coverage, count: count)
        for (index, value) in potential.enumerated() where !value.isFinite {
            throw RefractionError.invalidSample("potential", index: index)
        }
        self.side = side
        self.spacing = spacing
        self.potential = potential
        self.coverage = coverage
    }
}
