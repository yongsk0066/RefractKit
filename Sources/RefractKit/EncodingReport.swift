import Foundation

/// The on-disk and in-memory convention for a premultiplied sRGB height map.
/// The byte table spans normalized heights 0...1. The static encoder uses
/// 0...0.5 and doubles the optical scale to retain gradient magnitude.
public enum EncodingProfile: Int, Sendable {
    case v1 = 1

    public var codeCount: Int { 1 << 17 }
    public var bytesPerCode: Int { 2 }

    /// Returns the nearest table index. A midpoint selects the higher index.
    public func codeIndex(for height: Double) throws -> Int {
        guard height.isFinite, (0...1).contains(height) else {
            throw RefractionError.invalidParameter("normalized height")
        }
        return index(height)
    }

    func index(_ height: Double) -> Int {
        Int((height * Double(codeCount - 1)).rounded())
    }

    /// Decodes the linear, premultiplied value. A transparent black sample
    /// contributes zero. A gray value larger than alpha is never valid.
    public func normalizedHeight(gray: UInt8, alpha: UInt8) throws -> Double {
        guard gray <= alpha else { throw RefractionError.invalidParameter("premultiplied gray") }
        guard alpha > 0 else { return 0 }
        return Self.decode(Int(gray), Int(alpha))
    }

    static func decode(_ gray: Int, _ alpha: Int) -> Double {
        let u = Double(gray) / Double(alpha)
        let linear = u < 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4)
        return Double(alpha) / 255 * linear
    }
}

/// Quantization measurements for a static encoding. These describe stored
/// data before the system material and compositor sample it.
public struct EncodingReport: Sendable {
    public let profile: EncodingProfile
    public let encoding: FieldEncoding
    /// Absolute errors on the full stored map, including the exterior.
    public let normalizedHeight, coverage: ErrorSummary?
    /// Absolute potential error in square points, before display gain.
    public let potential: ErrorSummary?
    /// Displacement error in points on edges with two visible endpoints.
    public let edge: ErrorSummary?
    /// Change in signed edge error between frames, in points per second.
    public let driftPerSecond: ErrorSummary?
    /// Held-out errors on the decoded field, using the decoded aperture.
    public let validation: OffsetErrors
}

extension FieldEncoder {
    /// Encodes once and measures v1 quantization. For temporal measurements,
    /// supply an earlier field on the same grid, a fixed range for both
    /// fields and their actual elapsed time. No report treats a closed
    /// field as an observation of zero error.
    public static func analyze(_ field: OpticalField, range: ClosedRange<Double>? = nil,
                               previous: (field: OpticalField, elapsedSeconds: Double)? = nil,
                               validation: [OffsetSample] = []) throws -> EncodingReport {
        let result = try encode(field, range: range)
        let current = try DecodedField(field, result)
        let prior: DecodedField?
        if let previous {
            guard let range, previous.field.grid == field.grid,
                  previous.elapsedSeconds.isFinite, previous.elapsedSeconds > 0 else {
                throw RefractionError.invalidParameter("temporal comparison")
            }
            prior = try DecodedField(previous.field, encode(previous.field, range: range))
        } else {
            prior = nil
        }
        var edges = [Double](), rates = [Double]()
        var tested = try OffsetAccumulator().summary(requested: validation.count)
        if let current {
            tested = try current.field.compareOffsets(validation)
            func measure(_ i: Int, _ j: Int) {
                guard current.observed(i, j) else { return }
                let delta = current.edgeError(i, j)
                edges.append(abs(delta))
                if let prior, let previous, prior.observed(i, j) {
                    rates.append(abs(delta - prior.edgeError(i, j)) / previous.elapsedSeconds)
                }
            }
            for i in field.potential.indices {
                if i % field.side < field.side - 1 { measure(i, i + 1) }
                if i >= field.side { measure(i, i - field.side) }
            }
        } else {
            for (i, sample) in validation.enumerated() where !sample.point.finite || !sample.offset.finite {
                throw RefractionError.invalidSample("validation", index: i)
            }
        }
        return try EncodingReport(profile: .v1, encoding: result, normalizedHeight: current?.heightError,
                                  coverage: current?.maskError, potential: current?.potentialError,
                                  edge: ErrorSummary(edges), driftPerSecond: ErrorSummary(rates),
                                  validation: tested)
    }
}

private struct DecodedField {
    let field: OpticalField
    let error: [Double]
    let heightError, maskError, potentialError: ErrorSummary?

    init?(_ original: OpticalField, _ result: FieldEncoding) throws {
        guard result.field != nil else { return nil }
        let range = result.range
        let span = range.upperBound - range.lowerBound
        let count = original.potential.count
        var h = [Double](), m = [Double](), delta = [Double]()
        var values = [Double](), opacity = [Double]()
        h.reserveCapacity(count)
        m.reserveCapacity(count)
        delta.reserveCapacity(count)
        values.reserveCapacity(count)
        opacity.reserveCapacity(count)
        let table = FieldEncoder.lookup
        for i in original.potential.indices {
            let target = 0.5 * (original.potential[i] - range.lowerBound) / span
            let wire = table[EncodingProfile.v1.index(target)]
            let mask = (original.coverage[i] * 255).rounded() / 255
            let bias = (wire.height - target) * (2 * span)
            h.append(abs(wire.height - target))
            m.append(abs(mask - original.coverage[i]))
            delta.append(bias)
            values.append(original.potential[i] + bias)
            opacity.append(mask)
        }
        self.field = try OpticalField(side: original.side, spacing: original.spacing,
                                      potential: values, coverage: opacity)
        error = delta
        heightError = try ErrorSummary(h)
        maskError = try ErrorSummary(m)
        potentialError = try ErrorSummary(delta.map(abs))
    }

    func observed(_ i: Int, _ j: Int) -> Bool { field.coverage[i] > 0 && field.coverage[j] > 0 }

    func edgeError(_ i: Int, _ j: Int) -> Double {
        (error[j] - error[i]) / field.spacing
    }
}
