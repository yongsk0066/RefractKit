# Source compatibility

RefractKit 0.10.0 keeps the Swift entry points from 0.2. The display policy
accepts more configurations. Read the [migration notes](Migration.md)
before using lens availability as an application setting.

## Choose a product

| Product | What the host supplies | What the host owns |
| --- | --- | --- |
| RefractKit | Points, a field and an AppKit window | Placement, the foreground and the presentation transaction |
| RefractKitMetal | A unified-memory device and a compute pass that writes both textures | Command submission, fault handling and the decision to display a completed pair |

The package uses Swift 6 and targets macOS 14. RefractKitMetal depends on
RefractKit. Neither product has an external package dependency. A native
material also requires a suitable SDK, compiler and running system.
Check the [tested combinations](Compatibility.md) separately.

## Coordinate systems and defaults

- Measure the material square, its placement and the distance between
  field samples in points. Express the potential in square points.
  Use the backing scale only to describe the host. See
  [fields](Fields.md) for the grid and transform conventions.
- Pass a matched height map and mask to `display`. Opacity defaults to 1.
  The default display policy is `.verifiedOnly`. Calling `clear()`,
  passing a nil field or setting opacity to zero closes the aperture.
- A Metal reservation defaults to a single-density mask and
  `.commandCompletion`. Parameter storage defaults to zero bytes.
  A signal alone cannot prove that a command completed successfully.
  Hosts that explicitly use `.fieldSignal` must handle command failures.

## Isolation and lifetime

Keep AppKit and surface operations on the main actor. Use one serial
owner for placement, presentation and retirement. Coordinate that owner
with attachment and teardown. An immutable field can travel between
tasks. Never mutate the underlying pixels after encoding.

A pool can serve multiple producers. Each reservation grants one writer
one opportunity to encode. Finish writing the parameters before submitting
the command. Do not recycle the backing memory when the app drops its
last field reference. The provider can retain the image after that point.
See [presentation](Presentation.md) for the two-pose case.

On cancellation, close the appropriate exposure and discard its ticket.
Let a submitted command finish. Check the generation again before displaying
a result. [Prism](../Examples/Prism/README.md) demonstrates this sequence.

## Recover from a failed update

| Observation | Host response |
| --- | --- |
| `disabled` | Read the reason. Keep the document usable. Retry when the display, settings or host change. |
| `detached` | Attach to the current host and issue a fresh placement. |
| `allocation` or `filter` | Keep the foreground visible. Check the device, resources and provider before retrying. |
| `invalidImage` or `unsupportedLayout` | Reject the pair. Check the dimensions, row stride, format and command status. |
| Invalid parameters, dimensions, samples or counts | Fix input units and layout before creating another field. |
| Empty domain, out-of-range values, excessive gradients or a failed fit | Inspect coverage and the fit diagnostics. Use a new field only after checking its error. |

A flat field can also encode to a nil result. Keep the effect closed in
that case. Never reuse an earlier mask to cover a missing result.

## Detect interface changes

Run `Scripts/check-api` on a Mac with Xcode. It compares the package
manifest and the public Swift declarations of both modules with the
[reviewed snapshots](../Scripts/API). The snapshots include module imports,
default expressions, isolation annotations and conformances. The interface
omits raw enum values. Run the package tests to check the encoding profile
number and the mask sampling factors. The command prints
a diff and exits unsuccessfully when a snapshot changes. It never updates
the reviewed files.

The comparison covers the public Swift interface. It excludes the
`FramePlacement` SPI used by cooperating renderers. Applications should
use the documented placement methods. The SPI can change between builds.

The reference compiler was Apple Swift 6.4.4 with the macOS 27.3 SDK.
Compilers can spell the same declarations differently. Check an unexpected
diff with that toolchain and build the existing consumers before reviewing
a snapshot change. The command enables library evolution only to print
the interface. The package ships as source. The snapshots cannot establish
binary compatibility, timing or identical output from a new macOS build.
