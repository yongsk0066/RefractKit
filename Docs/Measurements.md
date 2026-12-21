# Measuring a lens

Use the same scene for a baseline, a lens and a second baseline. Keep the
chart stationary. The [configuration table](Compatibility.md) links to the
per-run readings and lists the exact builds the default policy accepts.

## With and without the lens

These captures show the static example at the same position on macOS 27.4
(26D5036g) in dark appearance at 2×. Compare the tick marks below the text
and the left edge of the blue circle.

| Lens off | Lens on |
| --- | --- |
| ![Straight ticks below the word Loupe on a grid](Images/loupe-off.png) | ![A circular lens enlarges the center letters and bends the ticks](Images/loupe-on.png) |

The measurements below use separate test patterns. They describe the optics.
These runs do not measure standalone presentation latency, WindowServer
cost or power consumption.

## Results for profile 1

On macOS 27.4 (26D5036g), a 160-point lens at 2× produced the following
results. We ran the chart twice in each appearance, in the order dark, light,
light, dark. Each run used 320 chart images. Results agreed across all four
runs to the precision shown here.

| Measurement | Result |
| --- | ---: |
| Horizontal and vertical response per point of requested motion | 0.995 pt on each axis |
| Largest error in the median offset across four unseen diagonals | 0.048 pt |
| Spherical cap, 95th percentile vector error on the 112 pt grating | 0.415 pt |
| Spherical cap, 95th percentile vector error on the 24 pt grating | 0.109 pt |
| Median contrast retained at 8 pt | 90.6% |
| Median color difference across 17 patch medians | 0.320 ΔE00 |
| Largest patch median | 1.369 ΔE00 |
| Largest channel change beyond the 2 pt guard, or after clearing | 0 of 255 |

We repeated the protocol at 120 and 200 points on the same build, in
light, dark, dark, light order at each size. Each row below uses 320
observations per run. Errors are in points. Contrast is the median ratio
of the 8-point grating amplitudes. The last column counts positions per
axis in the central disk. All positions passed the signal threshold.

| Side (pt) | Horizontal gain | Vertical gain | Largest diagonal error | 112 pt p95 | 24 pt p95 | Contrast | Positions |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 120 | 0.997 | 1.001 | 0.033 | 0.417 | 0.093 | 90.45% | 11,304 |
| 200 | 0.990 | 0.995 | 0.051 | 0.421 | 0.131 | 90.69% | 31,428 |

The 2-point guard and cleared background matched the reference in all
eight additional runs. These rows qualify square materials. Resizing the
document in [Prism](../Examples/Prism/README.md) leaves that square
unchanged. A custom aperture still needs its own visual checks.

The default policy uses the dark system material for the glass view in both
appearances. The parent window retains its own appearance. The
`.appCompatibility` policy inherits the host appearance for the glass too.
It reports an unverified result even on a listed build. In an earlier
light-appearance check, an input gray of 128 reached 187 and a gray of 208
clipped to 255. With the default material, we measured 129 and 208.
The Loupe examples use a dark overlay for an explicit unverified trial so the
compatibility policy inherits the intended material. An application that
leaves the overlay light can see the clipping above.

At 1× backing scale, the compatibility path uses an unsharp mask intensity
of 1.91 and scales displacement by 1.09 at a side of 80 points. The 2× tests
used intensity 1.06 and no displacement correction. The 1× settings have
no verified profile.

## Direction and scale

For a point at coordinate `z`, draw
`128 + 82 cos(2π(z / period + k / 4))` in sRGB bytes. Use four frames with
`k` from 0 through 3, first horizontally and then vertically. With samples
`a, b, c, d`, the complex response is `(a − c + i(d − b)) / 2`.
Multiply the response by the conjugate of the baseline response. Convert
the phase to points by multiplying by the period and dividing by 2π.
Invert the vertical sign for image rows that increase downward.

Use a 112-point grating to reduce phase ambiguity. Check smaller offsets
against a 24-point grating. Use the 8-point grating for contrast because
larger offsets can wrap. Exclude points with an amplitude below 16.4 on
either axis of the baseline or the lens and report the count. The 160-point cap had
20,108 valid positions and zero exclusions on each grating in the central
40-point radius. Pool the two axes for contrast.

A linear potential gives a constant requested displacement. Fit an affine
response to ramps of ±1 and ±3 points on each axis. Compare four diagonal
requests against the measured medians without refitting. The data files list
each request, the measured median and the Euclidean distance between them.

For the cap, use the radius, aperture, distance, index and encoding range
in the [example](../README.md#add-a-lens-to-your-app). At a position `p`
relative to the center, the target displacement in points is
`−9 p / √(112² − |p|²)`. Compute the norm of the difference between the
measured and requested vectors at each valid position.

## Color and aperture

Use even gray and colored patches to check for tint. Convert the sRGB samples
to Lab with a D65 white point. For each patch, take the median CIEDE2000
difference in the same central disk. Inspect the edge separately with lines,
a checkerboard and a colored grid. Check for changes more than two points
outside the aperture. Compare the full square with a flat
field and after clearing the lens.

The tests use separate chart and overlay windows. An independent observer
selects those windows for comparison. This samples the macOS composite,
which can differ from light emitted by a panel. It cannot establish physical
display latency, energy use or optical accuracy on an untested display.

## Inspect a transformed field

Run `Scripts/loupe field` in the package root. Choose **Pair**, adjust
**Angle** and **Scale**, then click **Inspect map**. This report measures
differences in the stored potential across visible edges. It uses point
units before macOS composites the glass. Switching to **Inspect vortex**
runs a separate eight-edge fit. The reported circulation belongs to that
synthetic field, regardless of the displayed lens.

To compare with a screen observation, keep the same phase pattern, display
configuration and lens position. Record the transform, boundary rule, source
grid and encoding range. Measure the errors at unused points. Keep a count
of points excluded for low contrast. The chart results above apply to the
recorded calibration, not every shape or scale the sliders allow.

## Repeating the observation

The [chart protocol](ChartProtocol.md) lists the stimulus order, sample
coordinates and digest format. Center a square lens of side S on the
320 × 232 pt chart. The window size stays constant across runs.
A separate test process limited the composite to those two windows.
Keep the leftmost 18 points clear for a stale-chart check. Wait at least
82 ms after each chart change. For a grating, compare this strip with the
requested wave. Retry if its mean absolute channel error reaches 3 of 255.

Sample ramps at the centers of an S × S grid. For an offset `(u, v)` use
`u × x + v × y` relative to the center, coverage one within 0.42S points and
zero elsewhere. Use the full range of the ramp for encoding. Use all three
periods for the horizontal and vertical +1 pt ramps, the first diagonal,
the reference chart, the cap and the cleared overlay. The other ramps and
diagonals need only the 112 pt grating. In addition, take the 17 patches,
a grid, lines, light and dark fixtures, a checkerboard and a sharp edge.
The readings report the response inside the center disk separately from the
limits on the uncovered background.

Each observation records a date, display class, duration and two SHA-256
digests. The first identifies the ordered chart samples. The second also
includes each sample's time relative to the first in microseconds.
The identical image measurements here came from distinct timelines.
The digests describe the original observations. New recordings will have
different times. The observer and recordings are separate from this package.

## Checking new results

Use the same pattern parameters for each run. The configuration table needs
at least two runs per appearance. Each run includes eight axial ramps, four
diagonal checks and the cap. Use the requested offsets and patch colors
listed in the linked data files. Keep a record of the observation method,
system build and chart samples when submitting a change.

`Scripts/calibration --check` verifies the file hashes and the following
limits on the recorded measurements. It cannot authenticate a recording
or confirm that runs were independent. The check requires distinct timeline
digests across all profiles. It checks the number of pixel centers in
the disk and two pooled contrast samples per valid position. The summary
does not identify the axis of each sample. The affine offset,
contrast and worst-patch limits were added during review after inspecting
these recordings. They are regression checks for subsequent measurements.
A pass on these twelve runs cannot predict results on another model or build.

| Check | Limit |
| --- | ---: |
| Valid samples on the 112 pt ramps | At least 99% |
| On-axis response | Within 5% of unity |
| Cross-axis response | At most 0.03 |
| Absolute affine offset in each axis | At most 0.15 pt |
| Largest diagonal median error | 0.15 pt |
| Cap vector error at the 95th percentile on both gratings | 0.65 pt |
| Valid samples on each cap grating | At least 99% |
| Median contrast retained at 8 pt | 88% to 112% |
| Median of 17 patch medians | 2 ΔE00 |
| Largest single patch median | 3 ΔE00 |
| Largest channel change beyond the guard | 1 of 255 |
| Largest channel change on the flat or cleared lens | 0 of 255 |
