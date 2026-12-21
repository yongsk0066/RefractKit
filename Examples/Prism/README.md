# Prism

Prism puts a movable lens over a resizable AppKit document. The grid, circles
and type are drawn by the app. The system supplies the background material.
The example has no capture or input monitoring permissions.

Run `Scripts/prism` from the checkout root. Build with Swift 6.2 or later
and a macOS 26 or newer SDK to include the glass provider. The package and
document can run on macOS 14 or later. The provider needs macOS 26 or
later at runtime. See the [verified combinations](../../Docs/Compatibility.md)
for the narrower range that actually displays a lens by default.

## Try it

1. Drag across the blue circles. Turn **Lens** off and on to compare the
   spacing of the rings. Click to place the lens without dragging.
   Use Option and an arrow key to move it by 12 points.
2. Choose **Ridge**. The lens is now a slanted capsule. Choose **Move** to
   sweep across the chart. Clicking the chart stops automatic motion.
3. Change the document size. The square stays the same size until you
   select a different width. Try both appearances and all three widths.
4. Move the window to another display. If the display does not match the
   table, the chart remains visible and the status explains what changed.
   Moving back to a verified display lets the example try again.
   When the document spans two displays, keep the whole square on the
   display hosting the child panel. If it crosses the edge, move the
   window or place the lens again to reopen it.

**Reduce Transparency** and **Increase Contrast** disable the lens.
**Reduce Motion** stops the automatic sweep. Manual placement still
works. Select **Move** again after turning off Reduce Motion. Prism never changes the system settings. If the Metal example
cannot allocate a field, select **Round** to try the CPU encoder.

## How it works

[Prism.swift](Sources/Prism/Prism.swift) owns an opaque document and a
borderless transparent child panel. The child covers only the chart,
ignores mouse events and moves with its parent. The lens inside the
panel uses a square measured in points. During a sweep the display link
changes the origin using elapsed time. The link stops on detach and does
no work for a stationary lens.

[Materials.swift](Sources/Prism/Materials.swift) caches the last shape
and width. It reuses a Metal pool for each width. Only one Ridge
command can be in flight. Switching to Round builds a spherical cap on
the CPU without waiting for that command. Cancelling a request prevents
a late result from attaching. It does not stop a committed GPU command.
Ridge writes both textures in
[one Metal kernel](Sources/Prism/Ridge.metal). Only a successful GPU
completion can publish a field. The [host](Sources/Prism/LensHost.swift)
checks the attachment generation on the main actor before display.
An old completion cannot reopen a lens after the user has closed it.

The Ridge shape is an uncalibrated example. Its cylindrical height profile
extends beyond the antialiased aperture so the gradient remains continuous
across the visible edge. The tests compare the Metal output to a CPU
reference at each width. They do not measure the optical response of
this shape on a display.

To run the tests, use `Scripts/check` in the repository root on a Mac
with a Metal device. The tests include a GPU command held behind a shared
event while the view is detached. The screen and backing scale still
need a physical display change to test end to end.
