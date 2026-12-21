# Working on RefractKit

Start by running the [loupe examples](README.md#try-the-loupe) against a
clean local checkout. Use a synthetic chart when reporting a visual issue.
For suspected privacy problems, follow the [reporting guide](SECURITY.md).

## Where to ask

- For a rendering problem, choose **Rendering issue** in Issues. Report the
  reason shown in the example when the lens is off.
- For a feature request, choose **Feature proposal** and describe the task
  the current API makes difficult.
- For a usage question, open a blank issue with the smallest example you can
  share. Ask about sensitive behavior [privately](SECURITY.md).

## Build and test

Use macOS with Xcode, Swift 6, the macOS SDK and Python 3.9 or later. The
glass provider needs Swift 6.2 or later, an SDK with the macOS 26 AppKit
interfaces and a compatible system. Metal tests need a unified-memory device.

```sh
Scripts/check
Scripts/check-api
Scripts/reference
```

The first command checks calibration files, documentation links and examples,
runs the package and Prism tests, and builds all four examples.
The second compares [the Swift interfaces](Docs/SourceCompatibility.md)
and package settings. The third builds a DocC archive for each module in
`.build/reference`. Open an archive in Xcode.
These checks use local sources. Use a current Xcode to run
the examples and the complete test suite.

When Swift 6.2 or newer targets an SDK that lacks the macOS 26 AppKit
interfaces, build the library with `swift build -Xswiftc -DREFRACTKIT_NO_NATIVE_GLASS`.
Swift 6.0 and 6.1 omit the native provider automatically. Without a provider,
you can still construct and encode fields. The host reports the effect as
unavailable.

## Change an optical field

Include a test for the smallest shape that reproduces the issue. State the
row order, units, spacing, range and mask convention. For a display change,
compare the same chart with the lens off and on. Record the macOS build,
backing scale, point size and appearance. Report weak signals and missing
frames alongside the comparison.

For a transform, test a point with a known gradient, a boundary sample and
a negative case. Keep the two displacement rules distinct. For a fit, include
the shape of the aperture, missing observations and a point outside the fit.
For a renderer, exercise stale work and command failure as well as success.

Keep Swift excerpts in sync with the example functions. If you add a new
excerpt, check it against its compiled source in `Scripts/check-docs`.

Only add measured configurations to [the calibration record](Calibration/Profiles.json).
Include the matching evidence in [the measurements directory](Docs/Measurements)
and run `Scripts/calibration`. Inspect both the generated Swift table and the
[list of configurations](Docs/Compatibility.md). Update the profile version for
a change in calibration that invalidates earlier measurements. Change the
version in `Calibration/Profiles.json`, `Scripts/calibration` and
`SurfaceSpec.profileVersion` together, then regenerate the table.

## Propose a change

Keep source, tests and documentation for one change together. Update the
[Unreleased section](CHANGELOG.md#unreleased) when behavior changes. For
internal work, explain why you skipped that entry in the pull request. Include
the commands you ran and identify any unavailable devices or checks. Keep
build artifacts, local directories, signing credentials and personal media
out of the repository.

## Preview release notes

Keep new entries under `Unreleased`. Use bullets and plain inline links.
For a release, move those entries to a single `## X.Y.Z - YYYY-MM-DD` section
and leave `## Unreleased` above it. From the candidate checkout, run
`Scripts/release-notes X.Y.Z OWNER/RefractKit` with the exact version and
repository owner. The command prints that section and points relative links
at the matching tag. It runs locally and never creates a tag or a release.
Before publishing, check that the tag points to the reviewed commit and
open each link in the preview.
