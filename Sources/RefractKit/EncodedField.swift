import CoreImage
import Foundation

/// A matched height map and aperture, ready for one surface.
/// Only immutable rasters enter the public CPU path. The Metal product pins
/// the storage behind each provider until Core Graphics releases it.
public struct EncodedField: Sendable {
    public let side: Int
    public let opticalScale: Double
    public let layout: FieldLayout
    let map: CIImage
    let aperture: CGImage
    let reusable: Bool

    package init(side: Int, opticalScale: Double, layout: FieldLayout,
                 map: CIImage, aperture: CGImage, reusable: Bool = false) {
        self.side = side
        self.opticalScale = opticalScale
        self.layout = layout
        self.map = map
        self.aperture = aperture
        self.reusable = reusable
    }

    /// Imports a square, tightly packed premultiplied sRGB grayscale map.
    /// Use trusted, pre-sized resources. The decoder is not an input sanitizer.
    /// The square PNG contributes its alpha channel directly. Its edge must
    /// equal the map width or twice that width. Supply the optical scale for
    /// the final point size, including any geometric scaling.
    ///
    /// The images may retain the data. If either value wraps external
    /// storage, keep that storage immutable until the images are released.
    public static func precomputed(side: Int, mapWidth: Int, rgba8: Data,
                                   aperturePNG: Data, opticalScale: Double) throws -> Self {
        _ = try checkedArea(side)
        let count = try checkedArea(mapWidth)
        try checkCount("rgba8", rgba8.count, count * 4)
        guard opticalScale.isFinite, opticalScale > 0 else {
            throw RefractionError.invalidParameter("opticalScale")
        }
        try rgba8.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for i in stride(from: 0, to: bytes.count, by: 4) {
                guard bytes[i] == bytes[i + 1], bytes[i] == bytes[i + 2], bytes[i] <= bytes[i + 3] else {
                    throw RefractionError.invalidSample("premultiplied gray", index: i / 4)
                }
            }
        }
        guard let provider = CGDataProvider(data: aperturePNG as CFData),
              let mask = CGImage(pngDataProviderSource: provider, decode: nil,
                                 shouldInterpolate: true, intent: .defaultIntent),
              mask.width == mask.height, mask.width == mapWidth || mask.width == 2 * mapWidth,
              [.first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly].contains(mask.alphaInfo),
              let color = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw RefractionError.invalidImage
        }
        let width = mapWidth * 4
        let texture = CIImage(bitmapData: rgba8, bytesPerRow: width,
                              size: CGSize(width: mapWidth, height: mapWidth), format: .RGBA8, colorSpace: color)
        let ratio = CGFloat(side) / CGFloat(mapWidth)
        let map = side == mapWidth ? texture : texture.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
        let layout = FieldLayout(mapWidth: mapWidth, mapBytesPerRow: width, mapFormat: .rgba8,
                                 maskWidth: mask.width, maskBytesPerRow: mask.bytesPerRow, maskFormat: .pngAlpha)
        return Self(side: side, opticalScale: opticalScale, layout: layout, map: map, aperture: mask, reusable: true)
    }

    // Quartz interprets a mask as the fraction blocked. R8 stores the fraction
    // transmitted. Decode it once, including on the zero-copy Metal path.
    package static func coverage(width: Int, rowBytes: Int, provider: CGDataProvider) -> CGImage? {
        let decode: [CGFloat] = [1, 0]
        return decode.withUnsafeBufferPointer { range in
            CGImage(maskWidth: width, height: width, bitsPerComponent: 8,
                    bitsPerPixel: 8, bytesPerRow: rowBytes, provider: provider,
                    decode: range.baseAddress, shouldInterpolate: true)
        }
    }
}
