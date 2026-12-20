# Transforming a field

Resize the aperture while controlling how far each point samples the background.

## Choose the displacement rule

At twice the scale, `relativeToShape` doubles a displacement and `fixedPoints`
keeps its length. Both rotate the direction with the lens. This function from
Field Loupe accepts a source field in points and an angle in degrees.

```swift
func makeFieldPreview(_ source: OpticalField, percent: Double, degrees: Double, offset: Double,
                      rule: DisplacementScaling) throws -> OpticalField {
    let placement = try FieldTransform.similarity(scale: percent / 100, radians: degrees * .pi / 180,
                                                  translation: SIMD2(offset, 0), preserving: rule)
    return try source.pullback(by: placement, boundary: .hide)
}
```

Pass the result to ``FieldEncoder``. Keep the range fixed for a sequence.
Start each frame from the original potential to avoid accumulating resampling
error. The `hide` boundary rule holds the nearest potential
and closes the mask outside the grid of sample centers.

## Check your result

Use ``EncodingReport`` to inspect the change in displacement after encoding.
Compare the elapsed time between two fields with the same sampling grid and
range when measuring temporal drift. An empty comparison returns no estimate.

For a fit, inspect ``FitDiagnostics`` and ``FitTopology`` first. Even if the
solver converges, requested offsets with nonzero circulation around a hole
cannot all be gradients of one potential. Use independent ``OffsetSample``
values to check the result between the fitted sample centers.
