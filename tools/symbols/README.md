# Symbol measurements

Use a booted 3× iOS 27.3 simulator. From the repository root run
`uv run --with numpy python tools/symbols/generate.py UDID` with its identifier. The program
does not manage the simulator. It replaces `Sources/CHost/SymbolTable.h`.
Regenerate the separate Material bounds with
`uv run --with fonttools python tools/material-bounds.py` if that font or
the name mapping changes.

`Measure.swift` sweeps every mapped name and its possible filled form at
8 through 60 points, in order of small, medium and large, then ultra light
through black. It records the image width, height, baseline from the top,
and left, top, right and bottom insets to pixels with alpha above 8/255.
All seven values are in pixels. The layout center is half the size. The
bitmap stays in memory only. UIKit can return nil even for names in the map.
Those names are omitted. For a small set of action badges, Flutter uses
the layout of a measured name with the same Material glyph or a related
shape. These are approximate measurements. The action keeps its own glyph.
`SymbolMetrics.lookup` prefers a direct measurement whenever one becomes
available. Other missing measurements report a square fallback.

`Direction.swift` compares RTL and LTR at 40 points. It chooses a mirror
when reflection has less alpha error than leaving the image alone or
the resource changes size. These entries get their own measurements and
a leading `~` in the index. This approximates changes inside a symbol
such as a badge moving to the other side.

The generator fits each of seven quantities to a line in 3× pixels,
rounding to nearest with half pixels rounded up. The slope is in units of
1/512. It tries zero intercept first, then ½, 1 and −½ pixel. For every
sample the predicted value before rounding must be at least y − 1½ and
strictly below y + 1½. The intersection of those intervals gives a range
of slopes. Series share a slope wherever those ranges overlap, including
across weights and scales. Right and bottom are fitted as absolute edges.

Widths, heights and baselines must also match at 11, 12, 13, 15, 16, 17,
20, 22, 28 and 34 points. Each line stores the ten corrections in one
16-bit base-three number. The ink edges need no corrections. Fractional
sizes interpolate. Sizes outside the sweep scale from the nearest endpoint.

The native table uses sorted names and bit-packed indices into per-field
dictionaries. Lookup reads only the requested record. The generator compiles
`check.c` with the actual C decoder and streams all measurements back through
it to verify the error limits and time the lookup. No raw data file is needed.

To compare SwiftUI's child dimensions with UIKit, compile `Verify.swift`
as in `generate.py` and pass symbol names to the resulting executable
via `xcrun simctl spawn UDID`. Each name checks five sizes at all weights
and scales. Inspect the output for mismatches and the final count.
