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
and the checkbox and slider values. Neither example saves screenshots or
persists the last setting.

## What the host needs to do

Respond to screen, backing scale, appearance and accessibility changes. Clear
or detach the old surface, then attempt a fresh attachment. The package checks
**Reduce transparency** and **Increase contrast** even in compatibility mode.
The host decides how to respond to **Reduce motion**. Keep controls readable
and operable with the lens off.

`RefractionView` returns no hit from hit testing. The example also sets
`ignoresMouseEvents` on the transparent overlay window. A view alone cannot
make a separate window pass clicks through to another application.

The [chart tests](Measurements.md) observe synthetic content using a separate
test process. The observer is outside the package and the examples.
