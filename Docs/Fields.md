# Choosing a field

Use a spherical cap for a circular loupe. For a freeform edge, supply signed
distances to `Lens.bezel`. For measured heights, use `Lens.heightMap`. Each
produces an `OpticalField` with two square arrays.

| Quantity | Convention |
| --- | --- |
| Shape | `side × side` samples, 1 to 4,096 per edge |
| Coordinates | Row zero is the top. X points right and Y points up. Use the center of each grid sample. |
| Spacing | Points between neighboring samples. The grid must span a whole number of points for encoding. |
| Potential | Square points. Its gradient gives the offset from an output point to the sampled source. |
| Coverage | Zero closes the aperture. One reveals the material. |

The backing scale describes the host display. It does not multiply source
offsets. For a 160-point lens sampled twice per point, use 320 samples with
a spacing of 0.5 in the CPU field. The Metal pool uses one sample per point.
The screen measurements cover spacing 1 only.

## Start from a shape

For height `h`, distance `D` and refractive index `n`, the constructors use the
thin-lens approximation `φ = D (n − 1) h`. The cap reaches zero height at the
aperture. For a bezel, positive signed distance points inward. A quintic
profile raises the height over the given width and then stays flat. You can
also supply the potential directly.

If you scale the geometry by a factor of `s` and want offsets to grow with it,
multiply the potential by `s²` and scale its coordinates by `s`. Increasing
the number of samples alone should leave the geometric scale unchanged.

## Transform a shape

A `FieldGrid` is centered at the origin. The center of column `i`, row `j`
is `spacing × (i − m, m − j)` with `m = (side − 1) / 2`. Angles increase
counterclockwise in radians. Array indices still run down the page.

[Field Loupe](../Examples/Loupe/Sources/FieldLoupe/Shapes.swift) converts the
angle slider from degrees and moves the field within a fixed window.

```swift
func makeFieldPreview(_ source: OpticalField, percent: Double, degrees: Double, offset: Double,
                      rule: DisplacementScaling) throws -> OpticalField {
    let placement = try FieldTransform.similarity(scale: percent / 100, radians: degrees * .pi / 180,
                                                  translation: SIMD2(offset, 0), preserving: rule)
    return try source.pullback(by: placement, boundary: .hide)
}
```

For a forward placement `y = A x + t`, the sampler finds the input point
`x = A⁻¹(y − t)` and evaluates `g φ(x) + b`. The gradient with respect to
`y` is `g A⁻ᵀ ∇φ(x)`. Translation and constant bias leave the gradient at
corresponding points unchanged. Pass the two columns of `A` as `xAxis` and
`yAxis`. A reflection is valid. A singular matrix, a nonfinite inverse or
a spectral condition number above 10⁸ causes an error.

For `A = s R`, `.relativeToShape` sets `g = s²` and `.fixedPoints` sets
`g = s`. The first scales the displacement by `s`. The second keeps its
length. A shear can change both direction and length with either scalar
gain. Use `gradient(_:)` to transform an analytical gradient. The finite
differences of a sampled image also depend on grid spacing and interpolation.

`pullback` interpolates the potential and the mask separately at sample
centers. Its boundary rule applies outside the rectangle of centers.
To keep a quarter turn from opening a covered edge, both the sampler and
`compareOffsets` treat a grid coordinate within `16 * max(1, side - 1).ulp`
of an integer as that integer. The tolerance is in grid steps, not points.

| Rule | Potential before gain and bias | Coverage |
| --- | --- | --- |
| `reject` | Throw at the first exterior sample | No output |
| `clamp` | Sample the nearest boundary point | Sample there |
| `hide` | Sample the nearest boundary point | Zero |
| `constant` | Use the supplied exterior value | Zero |

A discontinuity in the potential can shift the last visible samples. Check
the boundary as well as the center, even where the mask closes. To mix two
lenses on the same grid, use `addingPotential` with a constant weight.
By default it keeps the first aperture. Supply a new coverage array to
change it. Summing potentials gives one lookup. Sampling through two
successive lenses would evaluate the second at a displaced point.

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

In exact arithmetic a branch attached at one vertex can match every
target on the branch. On the weak bridge path the solver walks inward from
the tips, removes those targets from the load and restores the values in
reverse order before checking the grid. This keeps a large displacement
on a weak branch from hiding errors in a strongly constrained region.

The solver checks the largest diagonal correction and the residual norm
against 10⁻¹⁰ of their initial values. In the group basis, the norm uses the
merge weights. Each active group must also satisfy a local correction
limit relative to its own offset or starting correction. The local check
allows 32 ulps of the largest load normalized to the strongest merge,
or the square root of the smallest positive binary64 value if larger.
One huge displacement on a weak leaf can otherwise hide a large error
in an ordinary part of the lens.

The solver restores the pins and reapplies the original grid equations.
The grid residual must be within 10⁻⁸ of the initial norm. On the weak
bridge path a roundoff allowance can raise this tolerance to
8 ε √max(D) ‖√D φ‖₂. D is the diagonal and ε is machine epsilon.
A nearly disconnected column can have an initial load below this
allowance. When restoring a pin on a peeled branch, the solver checks
cycle differences before and after translation. It allows 10⁻⁸ of each
difference or eight ulps at the adjacent pre-translation values,
whichever is larger. Peeled edges do not enter that estimate. After reconstruction it compares every peeled edge with
its target in potential units. The tolerance is the greater of 10⁻⁸ of
the target magnitude and eight ulps of the target. Losing a nonzero
difference entirely fails the check even within that tolerance.

Peeling only handles branches that reduce to leaves. Cycles stay in the
linear system. A very large loading on a weak cycle can still dominate
a global residual. Check independent offsets in each region of interest.
The solver can continue after a failed grid check if a search direction
remains. Both `residualNorm` and `didNotConverge` report the grid norm
at the last iterate. The diagnostic status `.iterationLimit` also covers
an early stop when the pinned result cannot represent local differences.
A larger budget cannot recover precision lost at that origin.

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

## Read a fit report

`Lens.analyzeFit` uses the same solver as `Lens.fit`. A small equation
residual only means the solver found a solution to the least-squares
problem. The requested offsets can still have large errors.

- Inspect `status` first. With `noEdges` or `iterationLimit`, the report
  includes the measured topology but supplies no fitted field.
- Count independent cycles as edges minus vertices plus components.
  Check circulation around each complete cell and each remaining bounded
  face. A ring can contain no complete cell and still carry circulation.
  The integral is in square points. Divide by the walked perimeter for
  a mean tangential offset in points.
- Check `edge` for the weighted RMS and unweighted nearest-rank p95.
  Horizontal and vertical summaries are unweighted. At a sample center
  the probe takes centered differences where possible and one-sided
  differences at a boundary. A vector requires both axes.
- Supply independent `OffsetSample` values for `validation`. The fit never
  uses them as constraints. Interpolation requires each contributing sample
  to support the requested axis. Missing vectors and empty summaries are
  reported separately.

In Field Loupe, **Inspect vortex** fits the offsets `(−y, x)` on a 3 × 3
grid with the center removed. The perimeter is 8 pt. The requested
circulation is 8 pt². The fitted potential has zero circulation, leaving
a 1 pt RMS edge error.

## Encode once or use a fixed range

A range much wider than the signal can map both extremes to a single
height code, even at distinct table indices. The encoder returns a nil field in that case. Choose a
narrower shared range if the detail matters.

`FieldEncoder.encode` maps potential to normalized height in the lower half
of the unit interval. The optical scale equals twice the potential span times
the requested gain. The map encodes premultiplied gray in sRGB. Its alpha
contributes to the height code. A separate mask supplies coverage.

The optional `maximumGradient` limit applies in points before gain. At
each node it checks both sides of each axis, including masked samples.
It bounds the gradient at every corner of every bilinear cell. A rotated
corner therefore gets the same bound. A fully transparent R8 mask closes
the surface even when the original coverage was slightly above zero.

For a sequence, choose a common range wide enough for every frame. A sample
outside the range throws. Include samples just beyond the aperture when
choosing the range. Neighboring heights affect the gradient at the edge
even where the mask is zero. An effectively flat potential or empty aperture
produces a nil field so the host can show its original colors. The reported
encoding error is in normalized height units. When different potentials
collapse to one decoded height, `FieldEncoding.rms` and `maximumError`
still report the loss. No map is emitted, so decoded image statistics are
unavailable. An empty aperture or negligible input span stops encoding
before quantization. Compare the displayed displacement separately.

To load a prepared map, pass tightly packed premultiplied RGBA8 grayscale
and a square PNG with alpha to `EncodedField.precomputed`. The mask must have
the same width as the map or twice its width. Supply the scale for the final
size in points. Use trusted, size-bounded assets.

For a quantization check, use `FieldEncoder.analyze`. The report includes
absolute map and mask errors and the displacement error on edges with two
nonzero decoded mask values. With `previous`, it also reports the absolute
change in signed edge error per second. This requires a common grid,
an explicit shared range and a positive elapsed time. Only edges visible in
both decoded masks contribute. Missing observations yield nil.

The CPU encoder uses the lower half of profile 1’s normalized height range
and compensates in the optical scale. `EncodingProfile.v1.normalizedHeight`
decodes premultiplied gray and alpha bytes, with transparent black at zero.
A gray value above alpha is invalid. This calculation estimates quantization
before compositing. An on-screen test still has to measure displacement,
contrast and clipping.

See [presentation](Presentation.md) for changing a field on the GPU and
[measurements](Measurements.md) for the limits of the approximation.
