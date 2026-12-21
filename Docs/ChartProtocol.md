# Profile 1 chart protocol

This is the recipe for the [recorded measurements](Measurements.md).
It uses a test window and a separate observer. Neither the package nor
the sample apps record the display.

## Geometry

Use an opaque sRGB card measuring 320 × 232 points. Put a transparent
sRGB window above it. Center an S × S point material at (160, 116)
on the card. Repeat with S = 120, 160 and 200. Give the parent
the requested light or dark appearance. The verified material is dark in
both cases. At 2×, a single sample covers 640 × 464 pixels. Exclude the
cursor and all other windows.

Card coordinates run right and down from the top left, in points.
The sample at column `i` and row `j` in the central 2S × 2S pixels has
lens coordinates `x = (i + 0.5)/2 − S/2`, `y = S/2 − (j + 0.5)/2`.
Use the open disk `x² + y² < (S/4)²` for the central response.
For leakage use the region `x² + y² > (0.35S + 2)²` in the same square.

## Observation order

Run the following cases from top to bottom and left to right. Start with
no exposure. For a ramp (u, v), use `u x + v y` on the S × S grid of
point centers. Set coverage to one inside radius 0.42S points and zero
outside. Encode with unit gain and automatic range. For `cap` use the
[example field](../README.md#add-a-lens-to-your-app) at S = 160. Scale the
radius, aperture and distance to 0.70S, 0.35S and 90S/160. Keep the index
at 1.1 and encode in `0...(136 × (S/160)²)`.

| Cases | Requested offset (pt) or action |
| --- | --- |
| `off` | Empty background |
| `x1`, `xn1`, `y1`, `yn1` | (1, 0), (−1, 0), (0, 1), (0, −1) |
| `x3`, `xn3`, `y3`, `yn3` | (3, 0), (−3, 0), (0, 3), (0, −3) |
| `holdA`, `holdB` | (1.25, −2.125), (−1.75, 0.75) |
| `holdC`, `holdD` | (−0.625, −1.375), (2.5, 1.125) |
| `cap`, `flat`, `out` | Spherical cap, zero ramp, clear the exposure |

1. Run all horizontal gratings first, then all vertical gratings. For
   `off`, `x1`, `y1`, `holdA`, `cap` and `out`, use periods 112, 24, 8 in
   that order for each axis. Use 112 alone in the other ten cases. For each
   period, use the four phases 0, 1, 2 and 3. The card key is the axis,
   decimal period, a hyphen and the decimal phase, for example `x112-0`.
   Draw one gray stripe per pixel column or row using the formula in
   [Direction and scale](Measurements.md#direction-and-scale) at pixel
   centers. Round the sRGB byte to nearest, with ties away from zero.
2. Immediately after the gratings for `off`, `cap`, `flat` and `out`,
   present the following 24 cards, in order, one line at a time.

```text
grid
lines
night
check
prism
knot
solid-48
solid-128
solid-208
rgb-31-90-201
rgb-218-51-14
edge-160
solid-0
solid-16
solid-75
solid-183
solid-240
solid-255
rgb-19-196-88
rgb-92-47-165
rgb-227-174-35
rgb-65-180-205
rgb-254-70-149
rgb-110-24-22
```

There are 224 grating samples and 96 other samples. Wait 450 ms after
configuring the window and after setting each of `off`, `x1` and `cap`.
For other cases wait 60 ms. Wait at least 82 ms after changing a card.
Check the first 36 pixel columns of each grating against the commanded
wave as described in [Measurements](Measurements.md#repeating-the-observation).
Retry after 30 ms, at most 16 attempts including the first. Discard a run
if a grating never appears.

## Cards

All colors are integer sRGB triples. Rectangles have no antialiasing.
Clip their ends at the card edges. Draw later elements on top. Use full
width or height for a stripe unless specified.

- `solid` and `rgb` use the bytes in the key. `edge-160` uses gray 64 to
  the left of x = 160 and 192 to the right.
- `check` starts with gray 245. Fill 10 pt squares with gray 28 when the
  zero-based column and row add to an even number.
- `lines` starts with (244, 248, 255). At x = 10j draw 2 pt stripes in
  (29, 40, 75), using (0, 110, 241) instead at multiples of 40 pt. Draw
  1 pt stripes in (74, 86, 112) at y = 5 + 10j. Add a 4 pt stripe in
  (253, 92, 48) at y = 114.
- `prism` uses (246, 246, 238) as the background. Translate the origin to
  (160, 116) and rotate the downward-positive drawing context by 0.44
  radians. For j from −12 to 12, fill the rectangle at (23j − 11, −360)
  of size 23 × 720. Odd j use the background. For j modulo 8 equal to 0,
  2, 4 and 6 use (13, 38, 75), (255, 108, 77), (32, 122, 222) and
  (23, 199, 180) respectively.
- `knot` starts with (244, 247, 255). Cycle through (38, 83, 179),
  (15, 30, 54), (254, 116, 69) and (0, 143, 134). Use 5 pt vertical
  stripes at x = 20j + 2. For horizontal stripes use 4 pt at y = 26j + 8
  and start at the third color.
- `grid` and `night` use the palette below. Paint 1 pt grid lines at
  x = 10j and y = 10j + 6. In order, place blue at y = 85 (4 pt),
  red at y = 143 (3 pt), red at x = 130 (3 pt) and blue at x = 190
  (3 pt). Use antialiased bold monospaced system text in the ink color.
  Draw `0123456789ABCDEF` at (35, 98) in 26 pt. For j from 0 to 6, draw
  5j as two decimal digits at x = 40j + 34, y = 57 and 158 in 10 pt.

| Key | Background | Grid | Ink | Blue | Red |
| --- | --- | --- | --- | --- | --- |
| `grid` | 250 248 238 | 201 211 206 | 18 38 66 | 0 108 226 | 239 83 38 |
| `night` | 17 26 55 | 48 64 90 | 230 237 254 | 48 207 255 | 255 149 115 |

## Readings and digests

For the spherical cap, `width` gives the distribution of distances
from the componentwise median of the measured vectors. `vectorError`
gives distances from the requested vectors at the same coordinates.
Both are in points. Use linear interpolation between sorted observations
at percentile rank `p × (n − 1)` for p in [0, 1]. Calculate the color
statistics per pixel before taking percentiles. An even patch can have
identical median and 95th percentile differences.

For each accepted grating sample, take only the green channel in columns
`[320−S, 320+S)` and rows `[232−S, 232+S)`. For all other samples
use the full card in blue, green, red order without alpha. In both cases,
hash unsigned bytes in row-major order starting at the top left, with no
padding, header or compression. Format the SHA-256 as 64 lowercase hex
digits. Use the code below with one tuple per accepted sample. `pts` is the
presentation timestamp in seconds. The two streams have no byte-order mark.

```python
from hashlib import sha256

def digests(samples):
    raster, timeline = sha256(), sha256()
    origin = samples[0][3]
    for case, card, pixels, pts in samples:
        line = f"{case} {card} {sha256(pixels).hexdigest()}"
        dt = round((pts - origin) * 1_000_000)
        raster.update(f"{line}\n".encode("ascii"))
        timeline.update(f"{line} {dt}\n".encode("ascii"))
    return raster.hexdigest(), timeline.hexdigest()
```

At each size, the four runs on the recorded Apple M2 Max have identical
raster digests and four distinct timelines. The parent appearances differed, but the
dark material and chart bytes were the same. Different fonts, devices
or compositor versions can change a raster digest. To assess a new
configuration, compare the optical readings against the
[measurement limits](Measurements.md#checking-new-results).
