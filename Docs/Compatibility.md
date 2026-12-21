# Verified configurations

The default policy requires an exact match for the system build, point size,
backing scale, appearance and profile version. A different patch build can
change how the system material looks. Recheck when the window changes screens.

The [loupe examples](../README.md#try-the-loupe) use a 160-point lens.
[Prism](../Examples/Prism/README.md) moves a 120, 160 or 200-point lens
over a resizable window. The side below describes the square material.
It does not constrain the dimensions of the document window. A change to
the shape inside the square does not register a new configuration.
Building fields, fitting offsets and inspecting
quantization work without the glass provider.

| macOS | Side | Backing | Appearance | Test |
|---|---:|---:|---|---|
| 27.4 (26D5036g) | 160 pt | 2× | Light | [2026-12-20](Measurements/26d5036g-160-2x-light.json) |
| 27.4 (26D5036g) | 160 pt | 2× | Dark | [2026-12-20](Measurements/26d5036g-160-2x-dark.json) |
| 27.4 (26D5036g) | 120 pt | 2× | Light | [2026-12-20](Measurements/26d5036g-120-2x-light.json) |
| 27.4 (26D5036g) | 120 pt | 2× | Dark | [2026-12-20](Measurements/26d5036g-120-2x-dark.json) |
| 27.4 (26D5036g) | 200 pt | 2× | Light | [2026-12-20](Measurements/26d5036g-200-2x-light.json) |
| 27.4 (26D5036g) | 200 pt | 2× | Dark | [2026-12-20](Measurements/26d5036g-200-2x-dark.json) |

Profile 1 covers the response of the test chart described in
[Measurements](Measurements.md). It cannot predict the result of an arbitrary field.
See [the calibration source](../Calibration/Profiles.json) for the evidence hashes.

To test the host material on another configuration, opt in to `.appCompatibility` in a test
window. This keeps host and accessibility checks in place. The glass follows
the host appearance. Light material can [clip highlights](Measurements.md#results-for-profile-1).
Use a separate dark material window for a trial with the example colors.
The result is always unverified. Run `Scripts/calibration --check` to check this table.
