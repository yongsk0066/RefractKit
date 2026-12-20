import CoreImage
import Foundation

/// CPU encoding for a static field. A flat field closes the surface, leaving
/// the host's color unchanged. The errors use the normalized height domain.
public struct FieldEncoding: Sendable {
    public let field: EncodedField?
    public let rms, maximumError: Double
    public let range: ClosedRange<Double>
}

/// Converts a potential to a premultiplied sRGB height map.
public enum FieldEncoder {
    /// Pass the same range to every frame of a sequence. The encoder rejects
    /// samples outside it. A single static field can use its own extrema.
    /// The grid must span a whole number of points along each side.
    public static func encode(_ field: OpticalField, gain: Double = 1,
                              range fixed: ClosedRange<Double>? = nil,
                              maximumGradient: Double? = nil) throws -> FieldEncoding {
        let side = Double(field.side) * field.spacing
        guard let points = Int(exactly: side) else { throw RefractionError.invalidDimension }
        _ = try checkedArea(points)
        guard gain > 0, gain.isFinite else { throw RefractionError.invalidParameter("gain") }
        if let limit = maximumGradient {
            guard limit.isFinite, limit > 0 else { throw RefractionError.invalidParameter("maximumGradient") }
            // Use one-sided differences at the top and left boundaries.
            // Both components count at a corner, including sample zero.
            let width = field.side
            if width > 1 {
                for (i, phi) in field.potential.enumerated() {
                    let x = i % width == 0 ? i + 1 : i - 1
                    let y = i < width ? i + width : i - width
                    let dx = (phi - field.potential[x]) / field.spacing
                    let dy = (phi - field.potential[y]) / field.spacing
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
        let floor = 8 * max(1, abs(minPhi), abs(maxPhi)).ulp
        guard maxPhi - minPhi > floor, field.coverage.contains(where: { $0 > 0 }) else {
            return FieldEncoding(field: nil, rms: 0, maximumError: 0, range: range)
        }
        guard strength > 0 else { throw RefractionError.invalidParameter("opticalScale") }

        var rgba = Data(count: field.potential.count * 4)
        var sum = 0.0
        var worst = 0.0
        let table = lookup
        var maskBytes = Data(count: field.coverage.count)
        rgba.withUnsafeMutableBytes { (pixels: UnsafeMutableRawBufferPointer) in
            maskBytes.withUnsafeMutableBytes { (masks: UnsafeMutableRawBufferPointer) in
                for (i, phi) in field.potential.enumerated() {
                    let height = 0.5 * (phi - range.lowerBound) / span
                    let p = table[Int((height * Double(levels - 1)).rounded())]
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

    static let levels = 1 << 17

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
                let u = Double(g) / Double(a)
                let linear = u < 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4)
                codes.append(Code(gray: UInt8(g), alpha: UInt8(a), height: Double(a) / 255 * linear))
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
