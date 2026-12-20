import CoreImage
import Foundation

/// CPU encoding for a static field. A flat field closes the surface, leaving
/// the host's color unchanged. The errors use the normalized height domain.
public struct FieldEncoding: Sendable {
    public let field: EncodedField?
    /// Error against decoded heights, including non-flat inputs that
    /// collapse to a single height. If encoding stops before quantization
    /// (empty aperture or negligible input span), both values are zero.
    public let rms, maximumError: Double
    public let range: ClosedRange<Double>
}

/// Converts a potential to a premultiplied sRGB height map.
public enum FieldEncoder {
    /// Pass the same range to every frame of a sequence. The encoder rejects
    /// samples outside it. A single static field can use its own extrema.
    /// The extent must be integral in points, up to eight ulps. The optional
    /// gradient bound applies before gain, including masked samples. It checks
    /// every pair of horizontal and vertical one-sided differences at a node.
    /// The result has no field if every height encodes to the same value
    /// or the R8 mask rounds to zero everywhere.
    public static func encode(_ field: OpticalField, gain: Double = 1,
                              range fixed: ClosedRange<Double>? = nil,
                              maximumGradient: Double? = nil) throws -> FieldEncoding {
        let side = Double(field.side) * field.spacing
        guard abs(side - side.rounded()) <= 8 * side.ulp,
              let points = Int(exactly: side.rounded()) else { throw RefractionError.invalidDimension }
        _ = try checkedArea(points)
        guard gain > 0, gain.isFinite else { throw RefractionError.invalidParameter("gain") }
        if let limit = maximumGradient {
            guard limit.isFinite, limit > 0 else { throw RefractionError.invalidParameter("maximumGradient") }
            // Bounds the bilinear gradient at each cell corner. Considering
            // both adjacent cells makes a quarter turn preserve the bound.
            let width = field.side
            if width > 1 {
                for (i, phi) in field.potential.enumerated() {
                    let column = i % width
                    let left = column > 0 ? abs(phi - field.potential[i - 1]) : 0
                    let right = column + 1 < width ? abs(phi - field.potential[i + 1]) : 0
                    let up = i >= width ? abs(phi - field.potential[i - width]) : 0
                    let down = i + width < field.potential.count ? abs(phi - field.potential[i + width]) : 0
                    let dx = max(left, right) / field.spacing
                    let dy = max(up, down) / field.spacing
                    guard hypot(dx, dy) <= limit else { throw RefractionError.excessiveGradient(index: i) }
                }
            }
        }
        let minPhi = field.potential.min()!
        let maxPhi = field.potential.max()!
        let range = fixed ?? minPhi...maxPhi
        let span = range.upperBound - range.lowerBound
        let strength = gain * 2 * span
        guard span.isFinite, strength.isFinite else { throw RefractionError.invalidParameter("range") }
        if let bad = field.potential.firstIndex(where: { !range.contains($0) }) {
            throw RefractionError.outsideRange(index: bad)
        }
        let floor = 8 * max(1, maxPhi - minPhi).ulp
        guard maxPhi - minPhi > floor, field.coverage.contains(where: { $0 * 255 >= 0.5 }) else {
            return FieldEncoding(field: nil, rms: 0, maximumError: 0, range: range)
        }
        guard strength > 0 else { throw RefractionError.invalidParameter("opticalScale") }
        // Monotone quantization maps every interior sample between the
        // two endpoint codes. A constant code cannot carry a gradient.
        let profile = EncodingProfile.v1
        let lower = profile.index(0.5 * (minPhi - range.lowerBound) / span)
        let upper = profile.index(0.5 * (maxPhi - range.lowerBound) / span)
        // Several adjacent indices may share the same decoded height.
        let table = lookup
        if table[lower].height == table[upper].height {
            // The host remains clear, but a shared range may have lost a
            // nonzero signal. Report that loss without allocating an image.
            let level = table[lower].height
            var norm = 0.0
            var maximum = 0.0
            for phi in field.potential {
                let difference = 0.5 * (phi - range.lowerBound) / span - level
                norm = hypot(norm, difference)
                maximum = max(maximum, abs(difference))
            }
            return FieldEncoding(field: nil, rms: norm / sqrt(Double(field.potential.count)),
                                 maximumError: maximum, range: range)
        }

        var rgba = Data(count: field.potential.count * 4)
        var sum = 0.0
        var worst = 0.0
        var maskBytes = Data(count: field.coverage.count)
        rgba.withUnsafeMutableBytes { (pixels: UnsafeMutableRawBufferPointer) in
            maskBytes.withUnsafeMutableBytes { (masks: UnsafeMutableRawBufferPointer) in
                for (i, phi) in field.potential.enumerated() {
                    let height = 0.5 * (phi - range.lowerBound) / span
                    let p = table[EncodingProfile.v1.index(height)]
                    let error = abs(height - p.height)
                    sum += error * error
                    worst = max(worst, error)
                    pixels[4 * i] = p.gray
                    pixels[4 * i + 1] = p.gray
                    pixels[4 * i + 2] = p.gray
                    pixels[4 * i + 3] = p.alpha
                    masks[i] = UInt8((field.coverage[i] * 255).rounded())
                }
            }
        }
        let width = field.side
        guard let provider = CGDataProvider(data: maskBytes as CFData),
              let mask = EncodedField.coverage(width: width, rowBytes: width, provider: provider),
              let color = CGColorSpace(name: CGColorSpace.sRGB) else { throw RefractionError.allocation }
        let texture = CIImage(bitmapData: rgba, bytesPerRow: width * 4,
                              size: CGSize(width: width, height: width), format: .RGBA8, colorSpace: color)
        let ratio = field.spacing
        let map = ratio == 1 ? texture : texture.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
        let layout = FieldLayout(mapWidth: width, mapBytesPerRow: width * 4, mapFormat: .rgba8,
                                 maskWidth: width, maskBytesPerRow: width, maskFormat: .r8)
        let encoded = EncodedField(side: points, opticalScale: strength, layout: layout,
                                   map: map, aperture: mask, reusable: true)
        return FieldEncoding(field: encoded, rms: sqrt(sum / Double(field.potential.count)),
                             maximumError: worst, range: range)
    }

    /// A lookup table for a Metal kernel that must match CPU encoding.
    /// Entry i occupies two bytes in gray, alpha order. Both components
    /// are unsigned. Copy gray into all three color channels without
    /// applying another transfer function or multiplying by alpha.
    ///
    /// For normalized height h in 0...0.5, read the nearest entry to
    /// h × (heightCodes.count / 2 − 1), rounding ties toward the larger
    /// index. Create a buffer once per device and reuse it.
    public static let heightCodes: Data = {
        var result = Data(count: levels * 2)
        result.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            visitCodes { index, code in
                bytes[2 * index] = code.gray
                bytes[2 * index + 1] = code.alpha
            }
        }
        return result
    }()

    struct Code {
        let gray, alpha: UInt8
        let height: Double
    }

    static let levels = EncodingProfile.v1.codeCount

    // Metal-only clients retain the byte table without the CPU error table.
    static let lookup: [Code] = {
        var result: [Code] = []
        result.reserveCapacity(levels)
        visitCodes { _, code in result.append(code) }
        return result
    }()

    // Stable ordering chooses the first representation of an equal height
    // and the higher value at a midpoint.
    private static func visitCodes(_ visit: (Int, Code) -> Void) {
        var codes = [Code(gray: 0, alpha: 255, height: 0)]
        codes.reserveCapacity(32641)
        for a in 1...255 {
            for g in 1...a {
                codes.append(Code(gray: UInt8(g), alpha: UInt8(a), height: EncodingProfile.decode(g, a)))
            }
        }
        codes.sort { $0.height < $1.height }
        var unique = [Code]()
        for code in codes where code.height != unique.last?.height { unique.append(code) }
        var cursor = 0
        for k in 0..<levels {
            let target = Double(k) / Double(levels - 1)
            while cursor + 1 < unique.count,
                  abs(target - unique[cursor + 1].height) <= abs(target - unique[cursor].height) {
                cursor += 1
            }
            visit(k, unique[cursor])
        }
    }
}
