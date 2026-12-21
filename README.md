# RefractKit

Bend a grid, a drawing or text behind a transparent AppKit window. Supply the
shape of the lens as a height map and its outline as a mask. macOS composites
the background. Your app never needs to capture the screen.

![A round glass lens magnifies the middle of “Refract” and bends the blue disk and grid behind it. The original is on the left.](Docs/Images/refract.png)

*Illustration of refraction.* See the [chart measurements](Docs/Measurements.md)
for the effect on macOS. If you already use the package, see
[the migration notes](Docs/Migration.md).

## Try the loupe

The loupe examples start with a 160-point lens. The default policy accepts
120, 160 and 200 points on macOS 27.4 (26D5036g) at 2× in light or dark
appearance. See the
[verified configurations](Docs/Compatibility.md) for the measurement record.
The glass provider requires Swift 6.2 or later, a macOS 26 SDK or newer
and macOS 26 or later at runtime.

Choose one command from the root of your checkout. Each example draws the
[same chart](Docs/Measurements.md#with-and-without-the-lens). Toggle **Show
lens** to see which lines move.

```sh
Scripts/loupe static
Scripts/loupe field
Scripts/loupe metal
```

| Example | Try this |
| --- | --- |
| Static | Compare the letters at the center and edge of the circular lens. |
| Field | Rotate the capsule, shrink it and switch to **Fixed points**. |
| Metal | Drag the position slider to update two textures on the GPU. |

On an unlisted build, the chart stays visible and the window explains why
the lens is off. To try the current calibration on that build, run
`Scripts/loupe static --try-unverified`. This keeps the material dark in
the transparent lens window. Colors and displacement can still differ.

## Move a lens over a document

Run `Scripts/prism`. Drag across the grid, try **Move**, then resize the
window. The document and lens have independent sizes. Choose **Round** for
a spherical cap or **Ridge** for a mask and height map written by Metal.
[Prism](Examples/Prism/README.md) uses the verified configuration table.
Unlisted setups keep the document visible and explain why the lens is off.

## Add a lens to your app

Sign in with a GitHub account that can read this private repository.
Use the same account in Xcode or configure Git access for SwiftPM.
Copy the HTTPS URL from **Code** in this repository. Add it in Xcode and
select version **0.10.0**. For Swift Package Manager, set `repositoryURL`
to that URL and add `.package(url: repositoryURL, exact: "0.10.0")` to
your dependencies. For a checkout alongside your project, use
`.package(path: "../RefractKit")` instead.

Link **RefractKit** in Xcode or add
`.product(name: "RefractKit", package: "RefractKit")` to your target.
Link **RefractKitMetal** only if you write fields with Metal.
The package targets macOS 14. The glass provider requires Swift 6.2 or later and
the macOS 26 SDK or newer. With Swift 6.2 or later and an older SDK, see
[how to disable the provider in a SwiftPM command-line build](CONTRIBUTING.md#build-and-test).

To bend the chart in the example, place a transparent child window above
the chart window. The child sets `ignoresMouseEvents` so controls underneath
still respond. Set the child's `window.isOpaque = false`,
`window.backgroundColor = .clear` and
`window.colorSpace = .sRGB`. Install a square `RefractionView` measuring
160 points on each side. Prepare the field once.

```swift
import RefractKit

func makeLoupeField() throws -> EncodedField? {
    let lens = try Lens.sphericalCap(side: 160, radius: 112, aperture: 56,
                                     distance: 90, index: 1.1)
    return try FieldEncoder.encode(lens, range: 0...136).field
}
```

After the view joins the window, run `let field = try makeLoupeField()`
and `try view.display(field)` on the main actor. Move the view to move the
lens. Reuse the encoded field while its shape stays the same.

The view clears the lens when the screen, backing scale, appearance or
accessibility settings change. It also clears the lens before the window
minimizes or closes. Display the field again after the change or when the
window returns. Call `view.clear()` before transforming an ancestor view.
Keep the underlying content usable if the call throws. The
[static example](Examples/Loupe/Sources/StaticLoupe/StaticLoupe.swift)
and [window setup](Examples/Loupe/Sources/LoupeWindow/LoupeWindow.swift)
show how to display the lens again and keep the chart visible on failure.

## Rotate and resize a shape

An `OpticalField` stores a potential in square points and a separate
coverage mask. The gradient of the potential gives the source offset in
points. When enlarging the shape, decide whether to scale the offsets
or keep their length in points. This helper from
[Field Loupe](Examples/Loupe/Sources/FieldLoupe/Shapes.swift) accepts either
rule. It rotates around the center of the grid, then shifts the result
horizontally.

```swift
func makeFieldPreview(_ source: OpticalField, percent: Double, degrees: Double, offset: Double,
                      rule: DisplacementScaling) throws -> OpticalField {
    let placement = try FieldTransform.similarity(scale: percent / 100, radians: degrees * .pi / 180,
                                                  translation: SIMD2(offset, 0), preserving: rule)
    return try source.pullback(by: placement, boundary: .hide)
}
```

Pass `.relativeToShape` or `.fixedPoints` for `rule`. Use the same source field
and a fixed encoding range throughout the gesture. In the example,
**Inspect map** reports the displacement error introduced by encoding.
**Inspect vortex** shows why a scalar potential can't reproduce a swirl.

## Change the shape with Metal

Link **RefractKitMetal** as well if a compute kernel updates your lens.
Reserve a pair of textures, write the height and coverage, then commit your own
command buffer. The pair becomes available as one immutable `EncodedField`
after the GPU signals the write and the command completes successfully.
If the field arrives too late, retire the previous exposure and draw the
foreground on time.

The [Metal example](Examples/Loupe/Sources/MetalLoupe/MapRenderer.swift) writes
both textures on a unified-memory device. Its [presentation code](Examples/Loupe/Sources/MetalLoupe/MetalLoupe.swift)
keeps pending slider changes separate from the visible lens.

## Further reading

- [Choose a field and interpret fitting errors](Docs/Fields.md)
- [Coordinate the foreground, the mask and GPU writes](Docs/Presentation.md)
- [Source compatibility, defaults and error recovery](Docs/SourceCompatibility.md)
- [Privacy and accessibility](Docs/Privacy.md)
- [Build the reference documentation and run tests](CONTRIBUTING.md)
- [Changes](CHANGELOG.md) · [Security](SECURITY.md) · [Rights](NOTICE.md)
