# Choosing a field

Use a spherical cap for a circular loupe. For a freeform edge, supply signed
distances to `Lens.bezel`. For measured heights, use `Lens.heightMap`. Each
produces an `OpticalField` with two square arrays.

| Quantity | Convention |
| --- | --- |
| Shape | `side × side` samples, 1 to 4,096 per edge |
| Coordinates | Row zero is the top. X points right and Y points up. Sample at pixel centers. |
| Spacing | Points between neighboring samples. The grid must span a whole number of points for encoding. |
| Potential | Square points. Its gradient gives the offset from an output point to the sampled source. |
| Coverage | Zero closes the aperture. One reveals the material. |

The backing scale describes the host display. It does not multiply source
offsets. For a 160-point lens sampled twice per point, use 320 samples with
a spacing of 0.5.

## Start from a shape

For height `h`, distance `D` and refractive index `n`, the constructors use the
thin-lens approximation `φ = D (n − 1) h`. The cap reaches zero height at the
aperture. For a bezel, positive signed distance points inward. A quintic
profile raises the height over the given width and then stays flat. You can
also supply the potential directly.

If you scale the geometry by a factor of `s` and want offsets to grow with it,
multiply the potential by `s²` and scale its coordinates by `s`. Increasing
the number of samples alone should leave the geometric scale unchanged.

## Start from measured offsets

`Lens.fit` estimates a scalar potential for a grid of two-dimensional source
offsets. Each horizontal or vertical edge targets the average endpoint offset
along that axis. Zero coverage removes an edge. Otherwise its weight is the
smaller endpoint confidence. A zero confidence removes that sample's influence
without changing the aperture.

Only relative confidence matters. The solver divides the edge weights in
each connected component by their largest value. The residual uses these
normalized equations. RMS still uses the original relative edge weights
across the entire grid.

The solver fixes one value per connected component and solves the weighted
least-squares problem using preconditioned conjugate gradients. Isolated
samples have no measurable gradient.

If any connected component spans a confidence ratio of 1,000 or
more, the solver changes coordinates. It merges groups from strongest
to weakest edge and solves for the differences between group offsets.
When a weak edge connects two strongly constrained regions, the equation
for that connection only includes edges that cross the cut. Large forces
inside either region cancel before rounding. If only the weak connections
need more work, the solver holds the stronger groups fixed for that step.
It still checks the full system before returning.

The solver checks the largest diagonal correction and the residual norm
against 10⁻¹⁰ of their initial values. In the group basis, the residual
threshold has a floor of eight times machine epsilon times the largest
absolute entry of the right-hand side. A second check applies the original
equations to the fitted potential in pt² after restoring the pins. If this
check fails in the group basis, iteration continues.

The second check uses a relative tolerance of 10⁻⁸. With weak bridges the
load can be smaller than rounding error in the recovered potential. In that
case the grid check allows a floor of eight times machine epsilon times the
largest diagonal entry times the Euclidean norm of the potential. The fit
reports the actual grid residual. The `didNotConverge` error uses the same
units at the last iterate.

Edge weights must remain finite and positive
after normalization and division by the squared spacing. Extreme values
may still exhaust floating-point precision or the iteration limit. Inspect `edges`, `components` and
`isolatedSamples` before interpreting a small error.

- `rms` is the weighted root mean square error in points.
- `p95` and `maximum` summarize absolute edge errors in points, without weights.
- `residualNorm` measures progress solving the linear system. A rotational
  offset field can have a small residual and a large displacement error.

Use the fit during preparation. If it throws `didNotConverge`, inspect the
sampling grid, confidence and iteration budget before using the result.

## Encode once or use a fixed range

`FieldEncoder.encode` maps potential to normalized height in the lower half
of the unit interval. The optical scale equals twice the potential span times
the requested gain. The map encodes premultiplied gray in sRGB. Its alpha
contributes to the height code. A separate mask supplies coverage.

The optional `maximumGradient` check uses backward differences for each
axis, with a forward difference at the first row and column. It checks
the potential in points before applying gain.

For a sequence, choose a common range wide enough for every frame. A sample
outside the range throws. Include samples just beyond the aperture when
choosing the range. Neighboring heights affect the gradient at the edge
even where the mask is zero. An effectively flat potential or empty aperture
produces a nil field so the host can show its original colors. The reported
encoding error is in normalized height units. Compare the displayed
displacement separately.

To load a prepared map, pass tightly packed premultiplied RGBA8 grayscale
and a square PNG with alpha to `EncodedField.precomputed`. The mask must have
the same width as the map or twice its width. Supply the scale for the final
size in points. Use trusted, size-bounded assets.

See [presentation](Presentation.md) for changing a field on the GPU and
[measurements](Measurements.md) for the limits of the approximation.
