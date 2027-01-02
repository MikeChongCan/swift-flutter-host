# Where the code comes from

| Part | Source | Licence | Version |
|---|---|---|---|
| `bridge/` | Our swift-bridgegen repository | MIT (`bridge/LICENSE`) | Imported at `2ec21bc` with its history, excluding screenshots |
| `engine/` | https://github.com/v57/SwiftUI | MIT (`engine/LICENSE`) | commit `05fce18e98ca0f19598b1381f35d78bd4a389a48`, then our changes (see the git log of `engine/`) |
| `engine/Sources/Combine` | OpenCombine, as vendored by the engine | MIT | see its licence file |
| ICU time zone data in `flutter/android/src/main/assets/swift-host-tz` for Android and Windows | [Unicode icu-data](https://github.com/unicode-org/icu-data), unmodified format 44 little-endian resources | Unicode-3.0 (adjacent `LICENSE.txt`) | Version, commit, source URL and SHA-256 values in `pin.properties`. Refresh with `tools/time-zones --update VERSION COMMIT`. |
| Formatter compatibility in `Sources/FlutterBackend/WindowsFormatterZones.swift` | Zone names from the same Unicode data that round-tripped through the Windows Swift 6.4.4 default setter and a fresh formatter | Unicode-3.0 (same license) | Recheck with `tests/tools/windows_time_zone_test.py` on runtime changes. No rules or Windows key mappings come from this list. |
| QR decoding and `licenses/ZXing.txt` | [ZXing Core](https://github.com/zxing/zxing/tree/zxing-3.5.3) | Apache-2.0 | 3.5.3 |
| Android offline OCR and `licenses/Android-OCR.txt` | [Tesseract4Android](https://github.com/adaptech-cz/Tesseract4Android/tree/4.9.0) and its bundled libraries | Apache-2.0, Leptonica BSD-2-Clause, IJG, libpng (ship the notices with the app) | Standard 4.9.0, Tesseract 5.5.1, Leptonica 1.85.0, libjpeg 9f, libpng 1.6.48 |
| Offline language assets `eng`, `fra`, `chi_sim` | [tessdata_fast](https://github.com/tesseract-ocr/tessdata_fast/tree/87416418657359cb625c412a48b6e1d6d41c29bd) | Apache-2.0 (`licenses/Android-OCR.txt`) | 87416418657359cb625c412a48b6e1d6d41c29bd |
| Material Symbols (font of the engine's Android and Windows hosts, and `flutter/fonts`) | Google, cut to the glyphs we use by `engine/Android/tools/symbol-fonts` | Apache-2.0 | see its licence file; for Flutter in `flutter/LICENSE` |
| `flutter/fonts/HostUISans.ttf` and `HostUISans-Italic.ttf` | Inter (https://github.com/rsms/inter), subsetted with alternate six and nine (cv03 and cv04), renamed, and given iOS horizontal metrics by `tools/build-ui-font.py` from `tools/ios-font-metrics.json` | SIL OFL 1.1 | Inter v4.1 (`flutter/LICENSE`) |
| The numbers of the OKLab conversion in `Sources/FlutterBackend/Gradients.swift` | Björn Ottosson, https://bottosson.github.io/posts/oklab/ | public domain | 2020-12-23 |
| `addons/PostHog` | Our own code. The names, signatures and defaults are those of https://github.com/PostHog/posthog-ios (MIT) | MIT | the names of 3.98.2 |
| CLI argument parsing | https://github.com/apple/swift-argument-parser | Apache-2.0 | `cli/Package.resolved` |
| Runners, Gradle files and icons of the Todo example (`examples/todo/flutter/app`), CLI template (`cli/Templates/Project/flutter/app`) and test apps (`tests/*/app/android`, `tests/*/app/windows`) | `flutter create`, Flutter 3.50.1, then our changes | BSD-3-Clause (`licenses/Flutter-LICENSE.txt`) | see `.metadata` |
| `hostnet/rust` | crates.io, versions in `Cargo.lock` | see below | reqwest 0.13.5, hyper 1.13.1, tokio 1.55.0, native-tls 0.2.18, flate2 1.1.11 and what they need |
| Crates of the test `tests/rust` (not in the host or its package) | crates.io, versions in `Cargo.lock` | rusqlite MIT, SQLite public domain, thiserror MIT or Apache-2.0, UniFFI MPL-2.0 | made by `tools/android-rust`, not in git |
| Only in the prebuilt archives (`docs/prebuilt.md`): swift-crypto with BoringSSL, swift-toolchain-sqlite, and swift-syntax in the macro plug-in | https://github.com/apple/swift-crypto, https://github.com/swiftlang/swift-toolchain-sqlite, https://github.com/swiftlang/swift-syntax | Apache-2.0; BoringSSL and SQLite: see the texts in the archive | `tools/prebuilt-modules/Package.resolved` |

Licences of the 90 crates in the Windows library: MIT, Apache-2.0, MIT or Apache-2.0, 0BSD, Zlib and Unicode-3.0 (the ICU data for names in
other scripts). `cargo tree -e normal -f "{p} {l}"` lists them. A published app must ship their texts.

A text comparison of the engine with Apple's public interface files found 156 equal lines of 46,750 (lines of 25 characters or more):
declarations, plain assignments and 13 one-line bodies. No sign of copied source.

Everything else is our own code, under MIT (`LICENSE`).
