import CoreImage
import ImageIO
import Testing
@testable import RefractKit

@Suite struct StorageTests {
    private func png(width: Int, height: Int, alpha: Bool) throws -> Data {
        let bitmap = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = try #require(CGContext(data: nil, width: width, height: height,
                                             bitsPerComponent: 8, bytesPerRow: 4 * width,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        let bytes = NSMutableData()
        let image = try #require(context.makeImage())
        let stream = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(stream, image, nil)
        try #require(CGImageDestinationFinalize(stream))
        return bytes as Data
    }

    @Test func importedFieldsValidateBothRasters() throws {
        let data = Data([1, 1, 1, 4, 0, 0, 0, 0, 41, 41, 41, 41, 0, 0, 0, 255])
        let alpha = try png(width: 4, height: 4, alpha: true)
        let result = try EncodedField.precomputed(side: 6, mapWidth: 2, rgba8: data,
                                                   aperturePNG: alpha, opticalScale: 3)
        #expect(result.layout.maskFormat == .pngAlpha)
        #expect(result.layout.maskWidth == 4 && result.layout.mapWidth == 2)
        #expect(result.map.extent == CGRect(x: 0, y: 0, width: 6, height: 6))
        for wrong in [try png(width: 2, height: 2, alpha: false),
                      try png(width: 2, height: 4, alpha: true),
                      try png(width: 6, height: 6, alpha: true)] {
            #expect(throws: RefractionError.invalidImage) {
                try EncodedField.precomputed(side: 6, mapWidth: 2, rgba8: data,
                                              aperturePNG: wrong, opticalScale: 3)
            }
        }
        for bad in [[2, 1, 1, 255], [20, 20, 20, 19]] {
            var bytes = data
            bytes.replaceSubrange(0..<4, with: bad.map(UInt8.init))
            #expect(throws: RefractionError.invalidSample("premultiplied gray", index: 0)) {
                try EncodedField.precomputed(side: 6, mapWidth: 2, rgba8: bytes,
                                              aperturePNG: alpha, opticalScale: 3)
            }
        }
    }

    @Test func importedImagesRetainTheirOwnInputValues() throws {
        var pixels = Data([UInt8](repeating: 255, count: 16))
        var mask = try png(width: 4, height: 4, alpha: true)
        let field = try EncodedField.precomputed(side: 2, mapWidth: 2, rgba8: pixels,
                                                 aperturePNG: mask, opticalScale: 1)
        pixels.resetBytes(in: 0..<pixels.count)
        mask.removeAll()
        let context = CIContext(options: [.useSoftwareRenderer: true])
        var result = [UInt8](repeating: 0, count: 16)
        result.withUnsafeMutableBytes { raw in
            context.render(field.map, toBitmap: raw.baseAddress!, rowBytes: 8, bounds: field.map.extent,
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
        #expect(result.allSatisfy { $0 == 255 })
        #expect(field.aperture.width == 4)
        #expect(field.aperture.dataProvider?.data != nil)
    }

    @Test func fractionalSpacingAndMaskConvention() throws {
        let grid = try OpticalField(side: 2, spacing: 1.5, potential: [-1, 3, 1, 0],
                                    coverage: [0, 0.25, 0.5, 1])
        let result = try FieldEncoder.encode(grid, gain: 1.25, range: -2...4)
        let field = try #require(result.field)
        #expect(field.side == 3 && field.opticalScale == 15)
        #expect(field.aperture.isMask)
        let decode = try #require(field.aperture.decode)
        #expect(decode[0] == 1 && decode[1] == 0)
        let values = try #require(field.aperture.dataProvider?.data) as Data
        #expect(Array(values) == [0, 64, 128, 255])
    }

    @Test func tableIsAnIndependentValue() throws {
        var table = FieldEncoder.heightCodes
        #expect(table.count == 2 * FieldEncoder.lookup.count)
        let valid = FieldEncoder.lookup.enumerated().allSatisfy { i, pair in
            table[2 * i] == pair.gray && table[2 * i + 1] == pair.alpha
        }
        #expect(valid)
        table[0] = 255
        #expect(FieldEncoder.heightCodes[0] == 0)
    }
}
