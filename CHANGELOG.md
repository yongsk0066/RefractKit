# Changelog

## Unreleased

### Added

- Display a static lens in an AppKit window from a spherical cap, a height map,
  a signed distance field or measured offsets. Fitted fields report their
  displacement error.
- Update a lens on a unified-memory Metal device. The optional RefractKitMetal
  product pairs each height map with its coverage mask and a readiness signal.
- Check the window, accessibility settings and calibration before showing a
  lens. An unsupported configuration leaves the chart visible.
- Compare a static lens with a Metal lens on the same chart in the
  [loupe examples](Examples/Loupe).
