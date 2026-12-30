# Text typography and layout direction

`textScale(.secondary)` changes system text glyph sizing while retaining the original line height. The host interpolates a curve measured using the public macOS `ImageRenderer` for system fonts. Monospaced advances stayed unchanged in the measurement. Named fonts keep their own sizes. An enabled `.default` resets an inherited scale. A disabled modifier preserves the existing value.

`writingDirection(strategy: .contentBased)` selects the paragraph direction from its first strong Unicode bidi character or left/right directional isolate. It is the default. `.layoutBased` uses the environment layout direction. Text aligns to the environment by default, and fields and editors align to their writing direction. `multilineTextAlignment(strategy:)` lets you select either independently. Mixed base directions across multiple paragraphs share one base direction, and the renderer reports this limit.

`typesettingLanguage` passes an explicit language tag to Flutter paragraph and span shaping, including region and script subtags. On fields and editors it applies to the text and prompt. `.automatic` returns to the platform's automatic locale resolution. Flutter uses its own glyph fallback and line breaking rules. `textSelectionAffinity` sets the preference where one caret position can appear on either side of a wrap or directional boundary.

`layoutDirectionBehavior(.mirrors(in:))` mirrors view content in the chosen environment direction. `.mirrors` selects right-to-left. `flipsForRightToLeftLayoutDirection(true)` selects the same behavior. Shapes may override their `layoutDirectionBehavior` property. Their drawn and clipped paths mirror around the midpoint of the layout rectangle.

Flutter supports the typography settings in measurement and display. The legacy renderers report settings their text backends do not consume. [Unsupported API](unsupported-api.md)
