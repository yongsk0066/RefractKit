# Coordinating a lens with a foreground

Use the same Core Animation transaction to present both parts of a frame.

## Attach the material on the main actor

Set `window.isOpaque = false`, `window.backgroundColor = .clear` and
`window.colorSpace = .sRGB`. Choose an unflipped layer-backed parent. Insert
a transparent foreground view. Attach a ``RefractionSurface`` below it with
a ``SurfaceSpec`` that matches the size in points and the backing scale.
The surface controls only its own material and aperture.

Call the surface's placement method with an ``EncodedField`` and the lower-left
origin in parent coordinates. Show the returned ``Exposure`` and retain it
until retirement. A newer placement supersedes the old handle. Warming a
surface closes its aperture.

## Keep one owner for all writes

Keep the writer and all exposures on the main actor. They do not conform
to `Sendable` and have no internal locking. In Swift, a reference to the
attached writer cannot leave the main actor through a checked transfer.
Keep exclusive access from the first read through retirement and detach.

Within a transaction with implicit actions disabled, use ``SurfaceWriter``
to attempt a small translation. If it fails, place the new field explicitly
or retire the old exposure. Successful placement closes the
previous aperture. Show or retire the new exposure in the same transaction.

Use separate surfaces to alternate two exposures. Supply a matching
``ExposureStep`` to each one with opposite opacity changes. Use the same
absolute switch time as the foreground. When the frame arrives past its
boundary, show only the current exposure.

## Remove the surface

Ignore late work for a host that has closed. Retire the last visible handle,
let any active writer finish, then detach the surface on the main actor.
Check the new host before reattaching.

## Position a closed surface

After warming a surface, call `prepareTranslation(at:)` on the main actor if
the first dynamic field is still in flight. The aperture stays closed. A
pending or visible field prevents the move. Serialize this call with all
uses of the surface writer and check the next placement independently.
