# ``RefractKit``

Place a lens behind foreground content in a transparent AppKit window.

## Overview

Describe the lens with a scalar potential and a coverage mask. Changes in
potential determine where to sample the background. The mask determines how
much of the material to reveal. The app supplies both inputs. macOS composites
the material without giving the app an image of the desktop.

Start with ``Lens`` and ``FieldEncoder`` for a fixed shape. Move a
``RefractionView`` to reuse that shape in another position. Use
``RefractionSurface`` when the app already manages a foreground and needs to
change an exposure inside a transaction.

## Topics

### Build a static lens

- <doc:StaticLens>
- ``Lens``
- ``OpticalField``
- ``DisplacementFit``
- ``FieldEncoder``
- ``FieldEncoding``
- ``FieldLayout``
- ``EncodedField``

### Transform a shape

- <doc:TransformingFields>
- ``FieldGrid``
- ``FieldTransform``
- ``DisplacementScaling``

### Measure errors

- ``FitDiagnostics``
- ``FitTopology``
- ``Circulation``
- ``OffsetSample``
- ``OffsetErrors``
- ``ErrorSummary``
- ``EncodingProfile``
- ``EncodingReport``

### Display a lens

- <doc:DocumentWindow>
- <doc:CoordinatedPresentation>
- ``RefractionView``
- ``RefractionSurface``
- ``SurfaceWriter``
- ``Exposure``
- ``ExposureStep``

### Check the host

- ``Availability``
- ``SurfaceSpec``
- ``RefractionError``
