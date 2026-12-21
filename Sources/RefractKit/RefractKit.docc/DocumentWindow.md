# Move a lens across a resizable document

Keep the material square while the document changes size.

## Give the document and the lens separate hosts

Put the normal document in its own window. Attach a transparent, nonopaque
sRGB child window over the part of the document that can show a lens.
Let the child ignore mouse events so the document keeps its normal input.
Add a square ``RefractionView`` to the child. The Prism example uses a
separate display link only during an automatic sweep.

Use points to position the view. Resizing the document can change the
available rectangle. Recompute the child frame and clamp the lens origin
so that all four corners stay inside. A panel can extend onto another
display with a different backing scale. Check the position of the entire
square against the display that hosts the panel. If it cannot fit, call
``RefractionView/clear()``. Avoid stretching a mask to follow the document.

## Change width or display

Moving an unchanged lens reuses the field. Changing its width needs a
matching field. A change of screen, backing scale, appearance or
accessibility settings can invalidate the visible result. Clear it and
retry with the new host. Keep the document usable while the lens is
unavailable. Check ``Availability`` for the difference between a build
that can create fields and a host that can display them.

## Ignore stale completions

When preparing a field takes several updates, keep at most one preparation
in flight and check for cancellation before starting another.
Assign a generation to each attachment. On detach, increment the
generation before clearing the view. A GPU completion may still arrive
after cancellation. Keep the storage alive until it completes and only
publish a completed pair if its generation still matches on the main
actor. For hosts that coordinate several layers in a single transaction,
see <doc:CoordinatedPresentation>.
