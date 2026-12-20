import Foundation
import RefractKit

/// Keep a single scale across all shapes and slider positions. A 24 pt²
/// bezel plus a 12 pt² lobe stays below 48 pt² even at 114%.
let encodingRange = 0.0...48.0

enum Shape: Int {
    case capsule, tile, pair

    func makeField() throws -> OpticalField {
        let grid = try FieldGrid(side: 160)
        func lens(_ width: Double, _ height: Double, _ radius: Double,
                  center: SIMD2<Double> = .zero) throws -> OpticalField {
            let d = try Lens.roundedRectangle(on: grid, size: SIMD2(width, height),
                                               cornerRadius: radius, center: center)
            return try Lens.bezel(side: grid.side, signedDistance: d, width: 14,
                                  height: 4, distance: 60, index: 1.1)
        }

        switch self {
        case .capsule:
            return try lens(100, 38, 19)
        case .tile:
            return try lens(78, 72, 18)
        case .pair:
            let body = try lens(64, 66, 20, center: SIMD2(-12, 0))
            let lobe = try lens(48, 48, 24, center: SIMD2(22, 9))
            let aperture = zip(body.coverage, lobe.coverage).map { max($0, $1) }
            return try body.addingPotential(of: lobe, weight: 0.5, coverage: aperture)
        }
    }
}

func makeFieldPreview(_ source: OpticalField, percent: Double, degrees: Double, offset: Double,
                      rule: DisplacementScaling) throws -> OpticalField {
    let placement = try FieldTransform.similarity(scale: percent / 100, radians: degrees * .pi / 180,
                                                  translation: SIMD2(offset, 0), preserving: rule)
    return try source.pullback(by: placement, boundary: .hide)
}

/// A circulating offset has no single-valued potential. The hole removes
/// every complete grid cell, so the boundary walk matters here.
func inspectVortex() throws -> FitDiagnostics {
    let grid = try FieldGrid(side: 3)
    let samples = try (0..<9).map { i in
        let p = try grid.center(column: i % 3, row: i / 3)
        return SIMD2(-p.y, p.x)
    }
    return try Lens.analyzeFit(side: 3, offsets: samples, coverage: [1, 1, 1, 1, 0, 1, 1, 1, 1])
}
