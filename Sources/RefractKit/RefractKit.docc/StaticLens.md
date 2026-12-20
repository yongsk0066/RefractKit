# Building a static lens

Encode the lens once and reuse the field as the view moves.

## Prepare the field

For a circular lens that spans 160 points, start with the same number of
samples per edge. Leave a margin around the aperture so the effect ends
inside the host. This example uses a 56-point aperture radius.

```swift
import RefractKit

func makeLoupeField() throws -> EncodedField? {
    let lens = try Lens.sphericalCap(side: 160, radius: 112, aperture: 56,
                                     distance: 90, index: 1.1)
    return try FieldEncoder.encode(lens, range: 0...136).field
}
```

A field with constant potential produces no lens. Passing the resulting nil
value to ``RefractionView`` clears the old material.

For a custom shape, use a signed distance profile or a height map. Store the
top row first. X increases to the right and Y increases upward. Multiply the
sample count on one edge by the spacing in points to obtain the side of the
host. Increasing the backing scale doesn't change the shape's dimensions.

Measured offsets can contain rotation that a scalar potential cannot express.
Use ``DisplacementFit`` to inspect the remaining displacement error. Check
`edges`, `components` and `isolatedSamples` to see how the samples connect.

See <doc:TransformingFields> to rotate or resize the aperture and inspect
the error introduced by encoding.

## Place the view

The example puts the lens in a child window above the chart. It sets
`ignoresMouseEvents` on the child so the chart keeps receiving clicks.
Set `window.isOpaque = false`, `window.backgroundColor = .clear` and
`window.colorSpace = .sRGB`. Size the view to the field in
points. Once it joins the window, run `let field = try makeLoupeField()`
and `try view.display(field)` on the main actor. Keep `field` for subsequent
placements. Handle
``RefractionError`` by leaving the foreground in place.

The default policy requires a verified configuration. Changing to compatibility
mode opts into an unverified appearance. Both policies check the material
provider, Reduce Transparency, Increase Contrast, the profile version and
the actual host.

The view clears its lens on a change to the screen, backing scale, appearance
or accessibility settings, and before the window closes or minimizes.
Call `clear()` before you transform an ancestor. Display the field again
after the view settles and its axes line up with the window again.
If you manage a ``RefractionSurface`` directly, your app must observe these
changes and detach the surface until the window is ready.
