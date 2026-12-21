# Migrating between checkouts

## From 0.2.x

The public calls and default arguments from 0.2.0 still work in 0.10.0.
The compiler now checks the Sendable conformance of `FieldOutput`.
Run `Scripts/check-api` to [compare the two products](SourceCompatibility.md).
The following behavior depends on the current system and host.

Keep your existing imports and display calls. The default policy now
recognizes 120 and 200-point squares in the [listed configurations](Compatibility.md).
If an app used a 120 or 200-point square as a way to disable the effect,
call `clear()` explicitly. Resizing the parent window does not resample a
field. When changing the lens size, clear the old exposure and provide a
field with the new side. [Prism](../Examples/Prism/README.md) shows the
order for both synchronous geometry and asynchronous GPU output.

## From 0.1.x to 0.2.0

If your app already displays an encoded field, keep the same window, field
and presentation calls. These notes describe the transition from the 0.1.x source preview.

### Choose how the lens should move

| Goal | What to change |
| --- | --- |
| Move a fixed loupe over a drawing | Keep the encoded field. Move its view in points. |
| Rotate a shape inside a fixed window | Apply `FieldTransform.similarity` to the original field and encode the result. |
| Enlarge a lens and every displacement by the same factor | Select `.relativeToShape`. At twice the size, the potential grows by four. |
| Enlarge a lens but keep each displacement in points | Select `.fixedPoints`. At twice the size, the potential doubles. |
| Increase sampling density | Keep the extent in points fixed. Halve the spacing when doubling the side count. |
| Update textures in a renderer | Keep your existing command queue and `FieldPool`. |

A denser CPU grid changes sampling, even if the lens spans the same
number of points. `FieldPool` keeps one height sample per point. The
[screen measurements](Measurements.md) use a spacing of 1 pt. A spacing
of 0.5 pt is an example for the CPU field, with no display calibration.

Run `Scripts/loupe field`. Drag **Scale** down, switch between **Relative**
and **Fixed points**, then compare the same letters under the lens. **Pair**
uses a weighted sum of two potentials and a separate combined mask.
[Shapes.swift](../Examples/Loupe/Sources/FieldLoupe/Shapes.swift) contains the
geometry, transform and example fit.

### Keep existing assets

Profile 1 still uses 131,072 pairs of premultiplied gray and alpha bytes.
`EncodingProfile.v1` exposes the layout and the transfer function. Keep the
existing channel order for each texture, range and optical scale. There is no
asset conversion step. The default policy still checks the active configuration.
See [the current measurements](Measurements.md) for the sizes it accepts.

For a sequence, choose one range that also contains the resized potential
and exterior samples. Start each update from the source field. Resampling
the preceding frame on every update progressively smooths the edges.

### Add diagnostics where you need them

- Keep `Lens.fit` if you only need the fitted potential. Use `Lens.analyzeFit`
  to check the aperture, circulation, solver status and displacement errors.
- Pass independently measured points as `validation`. An unmeasurable axis
  contributes no error sample. Check the count before comparing RMS values.
- Use `FieldEncoder.analyze` to check quantization before testing the system
  material. To compare frames, supply the preceding field on the same grid,
  the common range and the elapsed time in seconds.

Both reports allocate working arrays. Compute them on a test input or in
response to an inspection request. [Fields](Fields.md) defines the units
and the limits of these estimates.

### Coordinate the first exposure

Clients of `RefractionView` need no extra step. If your renderer already
warms a `RefractionSurface` with the aperture closed, it can now call
`prepareTranslation(at:)` on the main actor before the first dynamic field
is ready. A false result leaves the placement unchanged. Only expose a ready
pair that belongs to the current frame. Keep all writer calls serialized.

See [Presenting a field](Presentation.md) for ownership and retirement. Calling
`warm` on a visible surface retires its current exposure.

### Check inputs near a limit

- If you use `maximumGradient`, check both sides of sharp corners. The
  previous check could miss one direction and accept a field after a
  half turn. The bound still applies before gain.
- Check for a nil field if every coverage value rounds to zero in R8.
  The encoder accepts integral point extents within eight ulps.
- A fit with very different confidence levels may take more iterations or
  report `didNotConverge`. Inspect the residual and the individual edges
  before raising the iteration limit. A precision failure can return
  `.iterationLimit` before the budget runs out. Check the range of
  displacements in that component before retrying.
- A host with a custom layer transform can now fail the placement check.
  Put the transformation in the optical field and leave the carrier in
  window coordinates.

If you use a fixed encoding range, handle a nil field even for varying
input. Quantization can collapse the entire range of sampled heights
to one code. Clear the previous lens when this happens.
