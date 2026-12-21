# Changelog

## Unreleased

## 0.10.0 - 2026-12-21

### Display and compatibility

- The default policy now accepts 120, 160 and 200-point squares on the
  [verified configurations](Docs/Compatibility.md). If your app previously
  used a 120 or 200-point square to hide the lens, call `clear()` explicitly.
  See the [migration notes](Docs/Migration.md#from-02x).
- The surface releases the height map and mask together. Between fields,
  a transparent mask keeps the aperture closed.
- By default, the pool waits for successful command completion and the
  last reader to release the image before reusing storage. Hosts using
  [field signals](Docs/Presentation.md) can reuse storage sooner and
  must handle command failures. Releasing the pool frees idle buffers
  even while a command is still running.

### Field calculations

- Preserve small differences between large coordinates when transforming
  a field. Handle very large and very small height ranges during encoding.
- Store repeated height codes once. Use a compact grid for dense fits
  with uniform confidence. Weighted and sparse fits keep their edge lists.

### Examples and tests

- Move a lens over a resizable document in [Prism](Examples/Prism/README.md).
  Drag the lens or use Option and the arrow keys. Prism pauses the sweep
  when the lens crosses a display edge. The Ridge example submits one
  command at a time and discards results for a previous attachment.
- Run `Scripts/check-api` to compare public signatures, default arguments,
  actor annotations and the package dependency graph with the
  [source compatibility records](Docs/SourceCompatibility.md).

## 0.2.0 - 2026-12-20

- Preserve small off-axis terms in `FieldTransform.gradient(_:)` and improve
  precision near the rim of very small spherical caps.
- Report quantization loss when a shared range maps values above the
  flatness threshold to a single height and the lens stays closed.
- Check each reconstructed branch against its target in the weak bridge
  solver, including trees with no cycles.

### New since the 0.1.x preview

- [Transform a field](Docs/Fields.md#transform-a-shape) in points. Rotate,
  translate, resize or shear the shape, choose how offsets scale and specify
  the boundary rule. Combine potentials on a shared grid.
- Check circulation in cells and around holes with `Lens.analyzeFit`. Measure
  errors on independent samples, inspect the effect of encoding and compare
  quantization across frames.
- Try a capsule, a rounded tile and a pair of overlapping lenses in
  [Field Loupe](Examples/Loupe/Sources/FieldLoupe). The
  [static and Metal examples](README.md#try-the-loupe) use the same chart.
- Position a warmed surface while the first field is still in flight.
  The surface stays closed until the renderer shows a ready field.
- The host check now rejects a transform applied directly to a view’s
  layer or its sublayers.
- Check both sides of a gradient limit and close masks that round to zero.
  Fits with large displacements on weak edges check local convergence.
  See [input limits](Docs/Migration.md#check-inputs-near-a-limit).
- Pass clicks through the material view. A rejected warm-up size leaves
  the previous exposure intact.

### From the 0.1.x preview

- Build a lens from a spherical cap, a height map, signed distances or
  measured offsets. Display it with `RefractionView` and inspect why a host
  or accessibility check disabled the lens.
- Use RefractKitMetal to write matched textures on a unified-memory device.

### Compatibility

- The [0.1.x migration guide](Docs/Migration.md) covers existing source
  checkouts. The 0.2.0 candidate retains profile 1, the original encoding
  and the default requirement for a verified configuration.
