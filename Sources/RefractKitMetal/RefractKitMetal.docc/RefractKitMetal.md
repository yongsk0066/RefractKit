# ``RefractKitMetal``

Produce matched height maps and coverage masks using a Metal command buffer.

## Overview

Link this product alongside RefractKit when your lens changes shape. The
caller owns the command queue and pipeline. A pool supplies output textures
and keeps their backing storage alive while readers retain the field.

Use one pool per point size and unified-memory device. The optional parameter
buffer can hold input that's ready just before submission. Its lifetime ends
with the reservation. Finish writing before commit.

Changing a lens inside a fixed surface leaves the pool dimensions unchanged.
A renderer can use the CPU field transform in RefractKit as a reference while
testing its own kernel. The pool schedules no transform or diagnostic pass.

## Topics

### Produce a field

- <doc:WritingFields>
- ``FieldPool``
- ``FieldBuffer``
- ``FieldOutput``
