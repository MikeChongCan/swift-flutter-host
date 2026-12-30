# System symbol rendering

Flutter renders system symbols with Material Symbols glyphs. The existing size, weight, mirroring, and baseline rules also apply to symbols drawn in `Text` and `Canvas`.

`symbolColorRenderingMode(.gradient)` applies a vertical light-to-dark tint within the glyph mask. `.flat` uses a solid fill. The gradient preserves the symbol's alpha and also works on the independent layers described below.

- `symbolRenderingMode(.monochrome)` uses one foreground tint. Palette and hierarchical modes can independently paint the centre and enclosure for supported circular and square symbols. A second foreground color supplies the enclosure in palette mode, while hierarchical mode derives its color from the primary tint with reduced opacity.
- Wi-Fi, speaker wave, and non-charging battery symbols have drawable progress layers. `symbolVariableValueMode(.color)` activates segments at thresholds and dims inactive segments. `.draw` progressively reveals the arcs and battery fill. Values outside 0 through 1 are clamped.
- Multicolor has built-in colors for checkmark, xmark, info, and person enclosures. Colors and vector geometry are defined by the host. Apple artwork and layer data are unavailable.

When an independent layer, variable-value geometry, or intrinsic color set is unavailable, the host draws the available glyph and reports the unsupported mode or value. Vector recipes accept up to two foreground colors. Non-color foreground styles on these layers use their resolved color and report the limitation. [Unsupported API](unsupported-api.md)

## Inserting and removing symbols

Use `transition(.symbolEffect)` for a scale and opacity transition on symbols in the inserted or removed subtree. The label’s ordinary text, adjacent controls and hit regions stay in place. `.appear` and `.disappear` support up and down scaling. `.symbolEffectsRemoved()` keeps a descendant out of the transition. The animation clock accepts positive finite speeds and finite repeat counts. A transition must finish to release an outgoing subtree, so continuous repetition reports a limitation.

`.drawOn` and `.drawOff` animate the host’s vector strokes, including checkmarks, plus and minus signs, crosses, enclosures, Wi-Fi, speaker and battery layers. `.wholeSymbol`, `.byLayer` and `.individually` control when those layers start. Glyphs without stroke data report the missing geometry and use the scale transition. These drawings stay in the Flutter renderer throughout the animation, including its final frame. They do not require Apple symbol files.

[SymbolEffectTransition](https://developer.apple.com/documentation/swiftui/symboleffecttransition)
