# Presenting a field

Choose `RefractionView` when the shape changes rarely. Use
`RefractionSurface` to update an existing surface in your own Core Animation
transaction.

## Assemble the host

1. Set `window.isOpaque = false`, `window.backgroundColor = .clear` and
   `window.colorSpace = .sRGB`. Give the window an unflipped, layer-backed
   parent with a transparent foreground child. Use a separate host for foreground
   layers that your renderer owns.
2. On the main actor, attach the surface to the parent below the foreground.
   Pass the actual backing scale in `SurfaceSpec`. The default policy checks
   the [calibration table](Compatibility.md) in addition to the live window.
3. Within your transaction, call `place(_:at:)` with a field of the same
   point size and the lower-left origin in parent coordinates. Call
   `show(opacity:)` on its exposure. Retain the exposure for retirement.
4. Retire the visible exposure when the foreground disappears. After all
   writers finish, call `detach()` on the main actor before removing the
   window. Attach again when the host configuration changes.

An exposure is a handle to a placement. Retiring it releases the writer’s
references to the height map and mask, even if you keep the handle.
Core Animation and other consumers can still retain an image and delay
buffer reuse.
If the host calls `requirePlacement()`, a pending exposure loses its mask
and its map. A visible exposure can still be retired by its owner.

With `RefractionView`, call `clear()` before transforming an ancestor.
Keep the layer and sublayer transforms at identity. The check reads model
values when the host is evaluated. It cannot follow in-flight animations.
Display the field again after restoring the geometry or reopening a window.

Keep the axes of the parent aligned with the window at one point per point.
Check again after changing the bounds, transforming an ancestor or
reparenting a view. Detach before making changes that can invalidate the host.

`warm(_:)` installs filters behind a closed aperture. It retires any visible
exposure. It can retain a reusable static map, but releases a dynamic
map after setup. The host still needs to place and show a field.

If the first dynamic pair is late, call `prepareTranslation(at:)` on the
main actor after warming with a reusable field. The call sets the anchor
of the closed surface. It cannot move a pending or visible exposure. It
returns false when no reusable map remains, after detachment or for a
nonfinite position. Serialize it with all calls to the writer.

Check `canTranslate` with the new field’s optical scale before reuse. A
successful preflight still requires `tryTranslate` to accept the actual
pair. If the position is out of bounds, use a regular main-actor placement
when the field arrives. Recheck frame ownership before opening the mask.
An earlier position alone never makes a later field ready.

## Update the shape

The [compute example](../Examples/Loupe/Sources/MetalLoupe/MapRenderer.swift)
uses a `FieldPool` on one unified-memory device. A pool has a fixed size in
points. Reserve a new pair for each update. A reservation is consumed exactly
once.

| Output | Format | Width |
| --- | --- | --- |
| Height | BGRA8 unorm, premultiplied gray | One sample per point |
| Coverage | R8 unorm, one reveals | One or two samples per point |

Use distinct texture indices. Write every sample of both textures, including
zero coverage outside the shape. Upload `FieldEncoder.heightCodes` once and
follow the [kernel](../Examples/Loupe/Sources/MetalLoupe/Loupe.metal) for
channel order. A double-density mask requires four coverage writes per height
sample. The two row strides can differ.

Supply a fresh command buffer that retains its resources. Leave it
unenqueued so you can discard the work if encoding fails. The encoding scope
ends the encoder and appends an event signal. If the closure throws, discard
the command. Otherwise commit it once. The caller owns the queue, generation
checks and error handling. Keep optional parameter storage private to that
reservation and finish writing it before commit.

By default, `encodedField(opticalScale:)` returns nil until the field signal
arrives and the command completes successfully. It checks the command's
status while the command is alive and remembers the result after release. Check
readiness on your next presentation opportunity. The call can also return
nil for an invalid scale or image creation failure. Skip the lens on that
frame and retire the old exposure if the foreground has advanced.

The optional `.fieldSignal` policy lets an existing renderer consume the
field before the command completes. Choose it only when the host already
coordinates writes, checks for command errors and handles cancellation.
The field signal cannot guarantee that the entire command will succeed.
Do not read or write the reservation after the encoding closure. Once the
event signals and the last provider releases its lease, signal mode allows
the pool to reuse the storage even if unrelated work is still in flight.
In either mode, storage can contain data from an earlier reservation.
Initialize every output and every parameter your kernel reads.

For the default policy, the pool checks both command success and the
last reader. If all readers release their images while the GPU is still
writing, the completion handler can return the pair later. If the GPU
finishes first, the last reader can return it. In both cases the event
value must match the reservation. Dropping the pool releases its idle
pairs without waiting for an outstanding writer.

The output and the two image providers keep storage alive independently.
A completed command alone cannot free a visible field. The pool caches up
to two idle pairs with ordinary masks and one with a double-density mask.
It can allocate more while readers retain old fields. Bound work in flight
in your renderer.

## Coordinate a moving foreground

Use the main actor for the writer and all its exposures. Neither handle
is `Sendable`. `SurfaceWriter` provides no locking or dispatch. Swift
prevents a checked transfer of an attached writer out of its isolation
domain. A custom queue alone cannot protect AppKit layout or display.
Keep a single owner for every read and write, including
preflight checks, placement, retirement and teardown. Never let a
completion callback mutate a handle concurrently. All AppKit work,
including hierarchy changes and absolute placement, runs on the main actor.

Disable implicit actions in the transaction you use for a frame. Each
successful placement closes the prior aperture. Call `show` before the
transaction ends or retire the new handle if the frame is cancelled.

After absolute placement, `tryTranslate(_:to:)` accepts a matching field with
the same optical scale within six points per axis for a 160-point surface.
This margin scales with the side. On failure the previous exposure stays
intact. Retire it if it no longer matches the foreground. Place on the main
actor to establish a fresh anchor.

For a discrete switch, prepare two surfaces. Give each an `ExposureStep`
with the same host time and interval as the foreground. Exchange opacity at
that boundary and leave an unavailable role closed. Retire both handles
when returning to a single pose. A stale handle cannot hide a newer exposure.

See the [example window](../Examples/Loupe/Sources/LoupeWindow/LoupeWindow.swift)
for lifecycle notifications and the [privacy guide](Privacy.md) for the
host's accessibility responsibilities.
