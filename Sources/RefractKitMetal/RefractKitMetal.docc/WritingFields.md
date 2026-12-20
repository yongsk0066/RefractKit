# Writing fields with Metal

Keep each height map and aperture together from reservation to retirement.

## Reserve storage

Create a ``FieldPool`` for one unified-memory device and one square side in
points. Reserve a ``FieldBuffer`` for each update. Ordinary masks use one
sample per point. Double-density masks use two samples per point on each
axis. The height texture always uses one sample per point.

In the encoding closure, bind the compute pipeline and inputs. The two output
texture indices must be distinct. Write all height and mask samples, including
zero coverage outside the aperture. Use BGRA8 unorm for height and R8 unorm
for coverage. Consult the row strides in the resulting field if you inspect
the layout.

## Commit once

Supply a command buffer with retained references that hasn't been enqueued.
The reservation ends the encoder and adds one signal after the write. If
encoding throws, abandon the command. On success, retain the ``FieldOutput``
and commit the buffer once. The library doesn't own the queue or schedule
another pass.

The default readiness policy requires both the write signal and confirmation
of successful command completion. With `.fieldSignal`, the caller takes
responsibility for command errors, including failures after the write. Use
this option only in a renderer that already handles those failures. Neither
policy waits for the GPU.

Storage may contain earlier writes. Fill every output and initialize every
parameter your kernel reads. A ready field can belong to an obsolete frame.
Check the current generation before use. If the field is late, advance the
foreground with the aperture closed.

## Bound outstanding work

The pool keeps up to two spare pairs with ordinary masks and one spare pair
with a double-density mask. Active fields and their image providers retain
their own storage. A slow reader can keep a pair alive after the GPU finishes.
Set an upper bound on work in flight in the host.

## Compare a compute kernel with a reference field

Use the same shape, point spacing and fixed range for both paths. Compare
the decoded gray and alpha values first. The Metal height texture stores
BGRA bytes. The CPU field uses RGBA. Match coverage on the intended grid,
including any doubled mask and all boundary samples. Ignore row padding
when comparing active samples and check it separately for stray writes.

Read textures only in a test harness after successful command completion.
An estimate from the CPU encoder cannot verify what a kernel wrote or what
the compositor displayed.
