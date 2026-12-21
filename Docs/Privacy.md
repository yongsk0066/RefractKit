# Privacy and accessibility

## What the lens receives

The host supplies an AppKit view, a field and a placement. The package reads
the window's backing scale, opacity, color space and appearance, the macOS
build, and two accessibility settings. It checks these values locally when
attaching a surface. The macOS compositor provides the glass material.

The two products contain no screen capture session, window enumeration,
clipboard reader, global input monitor or network client. They request no
Screen Recording, Accessibility or Input Monitoring permission. A host app
can have separate permissions and data handling of its own.

The examples display a chart they draw themselves. They receive window events
and the values of their controls. Field Loupe generates its test offsets in
memory. The inspection buttons compare those samples and the encoded field.
The examples neither save screenshots nor persist control values.

The fitting and encoding reports use the data the caller passes to them.
They never sample other windows. If you export a report from your own app,
keep private measurements out of issue reports.

## What the host needs to do

Respond to screen, backing scale, appearance and accessibility changes. Clear
or detach the old surface, then attempt a fresh attachment. The package checks
**Reduce transparency** and **Increase contrast** even in compatibility mode.
The host decides how to respond to **Reduce Motion**. Keep controls readable
and operable with the lens off. [Prism](../Examples/Prism/README.md)
stops its automatic sweep and offers placement through a menu, Option
and the arrow keys, or a drag in its own window. No global keyboard
monitor is involved.

`RefractionView` returns no hit from hit testing. The example also sets
`ignoresMouseEvents` on the transparent overlay window. A view alone cannot
make a separate window pass clicks through to another application.

The [chart tests](Measurements.md) observe synthetic content using a separate
test process. The observer is outside the package and the examples.

## Choosing a backdrop

A transparent window can show the effects of material on windows behind
it, including windows from other apps. The renderer does not receive their
pixels. For a predictable example or a recording, put an opaque chart you
own behind the lens. The sample apps use this arrangement.
