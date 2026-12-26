#!/usr/bin/env swift
// Measures the horizontal advance widths, optical-size variation, size-dependent
// tracking, tabular digits, and kerning pairs of iOS's system fonts using CoreText
// and UIFont, and writes a JSON table to stdout.
//
// Run inside a booted iOS simulator (e.g. iOS 27.3):
//   SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
//   swiftc -O -sdk "$SDK" -target arm64-apple-ios18.0-simulator \
//     tools/measure-ios-font.swift -o /tmp/measure-ios-font
//   xcrun simctl spawn <UDID> /tmp/measure-ios-font > tools/ios-font-metrics.json

import CoreText
import Foundation
import UIKit

let unitsPerEm: Double = 2048.0

let allWeights: [(css: Int, name: String, value: UIFont.Weight)] = [
    (100, "ultraLight", .ultraLight),
    (200, "thin", .thin),
    (300, "light", .light),
    (400, "regular", .regular),
    (500, "medium", .medium),
    (600, "semibold", .semibold),
    (700, "bold", .bold),
    (800, "heavy", .heavy),
    (900, "black", .black),
]

func makeFont(
    size: CGFloat,
    weight: UIFont.Weight,
    design: UIFontDescriptor.SystemDesign = .default,
    italic: Bool = false,
    monospacedDigits: Bool = false
) -> UIFont {
    if monospacedDigits && design == .default && !italic {
        return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
    var font = UIFont.systemFont(ofSize: size, weight: weight)
    var desc = font.fontDescriptor
    if design != .default, let d = desc.withDesign(design) {
        desc = d
    }
    if italic, let d = desc.withSymbolicTraits(desc.symbolicTraits.union(.traitItalic)) {
        desc = d
    }
    if monospacedDigits {
        let feature: [UIFontDescriptor.FeatureKey: Any] = [
            .type: kNumberSpacingType,
            .selector: kMonospacedNumbersSelector,
        ]
        desc = desc.addingAttributes([.featureSettings: [feature]])
    }
    font = UIFont(descriptor: desc, size: size)
    return font
}

/// Returns glyph advance in 2048-UPM font units, or nil if the font has no native glyph.
func glyphAdvanceUnits(_ cp: UInt32, font: UIFont, size: CGFloat) -> Double? {
    let ct = font as CTFont
    guard let scalar = UnicodeScalar(cp) else { return nil }
    let utf16 = Array(String(scalar).utf16)
    var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
    guard CTFontGetGlyphsForCharacters(ct, utf16, &glyphs, utf16.count), glyphs[0] != 0 else {
        return nil
    }
    var adv = CGSize.zero
    CTFontGetAdvancesForGlyphs(ct, .horizontal, &glyphs, &adv, 1)
    return Double(adv.width) / Double(size) * unitsPerEm
}

/// Returns shaped advance of a string via CTLine in points.
func ctLineWidth(_ text: String, font: UIFont) -> Double {
    let attr = NSAttributedString(string: text, attributes: [.font: font])
    let line = CTLineCreateWithAttributedString(attr)
    return CTLineGetTypographicBounds(line, nil, nil, nil)
}

/// Returns shaped advances of individual glyphs for a string via CTRun.
func ctRunAdvances(_ text: String, font: UIFont) -> [Double] {
    let attr = NSAttributedString(string: text, attributes: [.font: font])
    let line = CTLineCreateWithAttributedString(attr)
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    var result: [Double] = []
    for run in runs {
        let count = CTRunGetGlyphCount(run)
        var advs = [CGSize](repeating: .zero, count: count)
        CTRunGetAdvances(run, CFRangeMake(0, count), &advs)
        for a in advs { result.append(Double(a.width)) }
    }
    return result
}

func targetCodepoints() -> [UInt32] {
    var cps: [UInt32] = []
    // ASCII printable
    cps.append(contentsOf: 0x0020...0x007E)
    // Latin-1 Supplement printable (skip C1 controls)
    cps.append(contentsOf: 0x00A0...0x00FF)
    // Latin Extended-A
    cps.append(contentsOf: 0x0100...0x017F)
    // Extra Latin / spacing modifiers used in UI copy
    cps.append(contentsOf: [0x0192, 0x02C6, 0x02DC])
    // Combining Diacritical Marks
    cps.append(contentsOf: 0x0300...0x036F)
    // Common typographic spaces, dashes, quotes, punctuation
    cps.append(contentsOf: 0x2000...0x200B)
    cps.append(contentsOf: 0x2010...0x2027)
    cps.append(contentsOf: 0x2030...0x203A)
    cps.append(contentsOf: [0x2044, 0x2052, 0x2060])
    // Currency symbols
    cps.append(contentsOf: 0x20A0...0x20CF)
    // Common UI/math symbols
    cps.append(contentsOf: [0x2122, 0x2212, 0x2215, 0x2219, 0x221E, 0x2248, 0x2260, 0x2264, 0x2265])
    return cps
}

func r2(_ v: Double) -> Double { (v * 100.0).rounded() / 100.0 }
func r4(_ v: Double) -> Double { (v * 10000.0).rounded() / 10000.0 }

// 1. Determine codepoints natively present in .SFUI-Regular.
let ref17 = makeFont(size: 17, weight: .regular)
let allCps = targetCodepoints()
let nativeCps = allCps.filter { glyphAdvanceUnits($0, font: ref17, size: 17) != nil }

// 2. Measure size-dependent tracking and optical-size blend for sizes 8...60.
// At sizes <= 17 (opsz=17) and sizes >= 28 (opsz=28), the advance delta per em
// relative to size 17 / 28 is constant across glyphs (pure tracking from SF Pro's trak table).
// Between 17 and 28, SF Pro blends opsz from 17 to 28 with a piecewise linear curve
// while also applying size-dependent tracking.
let ref28 = makeFont(size: 28, weight: .regular)
let h17 = glyphAdvanceUnits(0x48, font: ref17, size: 17)!
let sp17 = glyphAdvanceUnits(0x20, font: ref17, size: 17)!
let h28 = glyphAdvanceUnits(0x48, font: ref28, size: 28)!
let sp28 = glyphAdvanceUnits(0x20, font: ref28, size: 28)!
// Pure optical-size difference between H and space at 28 vs 17 (cancels tracking):
let opszSpanHMinusSp = (h28 - h17) - (sp28 - sp17) // 68.0 units

var sizeTable: [[String: Any]] = []
for sz in 8...60 {
    let f = makeFont(size: CGFloat(sz), weight: .regular)
    let h = glyphAdvanceUnits(0x48, font: f, size: CGFloat(sz))!
    let sp = glyphAdvanceUnits(0x20, font: f, size: CGFloat(sz))!
    let dH = h - h17
    let dSp = sp - sp17
    let opszT: Double
    if sz <= 17 {
        opszT = 0.0
    } else if sz >= 28 {
        opszT = 1.0
    } else {
        opszT = ((dH - dSp) / opszSpanHMinusSp)
    }
    // Remove the optical-size shift of H to isolate pure tracking delta relative to 17pt:
    let hOpsz = h17 + opszT * (h28 - h17)
    // Wait: h28 itself includes (track(28) - track(17)), so isolate tracking cleanly:
    // Let trackRel17(sz) be the tracking delta relative to 17pt in 2048-UPM units.
    // We can compute exact track(28) - track(17) from the step 28 -> 29 or check across glyphs.
    // Better: record dH, dSp, opszT, and actual advances of key probes directly!
    let m = glyphAdvanceUnits(0x6D, font: f, size: CGFloat(sz))!
    let i = glyphAdvanceUnits(0x69, font: f, size: CGFloat(sz))!
    let zero = glyphAdvanceUnits(0x30, font: f, size: CGFloat(sz))!
    sizeTable.append([
        "size": sz,
        "opszT": r4(opszT),
        "dH": r2(dH),
        "dSpace": r2(dSp),
        "H": r2(h),
        "m": r2(m),
        "i": r2(i),
        "space": r2(sp),
        "zero": r2(zero),
        "hOpszApprox": r2(hOpsz),
    ])
}

// 3. Measure all native codepoints across all 9 weights at key optical sizes:
//    17pt (Text master, opsz=17) and 28pt (Display master, opsz=28)
//    for both Roman and Italic, plus tabular digits (0..9).
func measureStyle(italic: Bool) -> [String: Any] {
    var bySize: [String: Any] = [:]
    for sz in [17, 28] {
        var byWeight: [String: Any] = [:]
        var tabularByWeight: [String: [Double]] = [:]
        for w in allWeights {
            let f = makeFont(size: CGFloat(sz), weight: w.value, italic: italic)
            var advs: [String: Double] = [:]
            for cp in nativeCps {
                if let u = glyphAdvanceUnits(cp, font: f, size: CGFloat(sz)) {
                    advs[String(format: "U+%04X", cp)] = r2(u)
                }
            }
            byWeight[String(w.css)] = advs

            let fTab = makeFont(size: CGFloat(sz), weight: w.value, italic: italic, monospacedDigits: true)
            var tDigits: [Double] = []
            for d in 0...9 {
                let s = "\(d)"
                let wPt = ctLineWidth(s, font: fTab)
                tDigits.append(r2(wPt / Double(sz) * unitsPerEm))
            }
            tabularByWeight[String(w.css)] = tDigits
        }
        bySize[String(sz)] = [
            "advances": byWeight,
            "tabularDigits": tabularByWeight,
        ]
    }
    return bySize
}

let romanData = measureStyle(italic: false)
let italicData = measureStyle(italic: true)

// 4. Measure kerning pairs at 17pt and 28pt across key weights.
// Kerning = (CTLine("ab") - adv("a") - adv("b")) / size * 2048.
// Scan all ASCII x ASCII pairs + common punctuation/quotes/dashes x ASCII + Latin-1 letters x ASCII/Latin-1.
func measureKerning(size: Int, weight: UIFont.Weight, italic: Bool, threshold: Double = 4.0) -> [[Any]] {
    let f = makeFont(size: CGFloat(size), weight: weight, italic: italic)
    let sz = Double(size)
    // Build candidate character sets:
    // Full N x N on ASCII printable + curly quotes + dashes + ellipsis + guillemets + Latin-1 letters
    var kernCps: [UInt32] = []
    kernCps.append(contentsOf: 0x0020...0x007E)
    kernCps.append(contentsOf: [0x00AB, 0x00BB, 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2026])
    // Cache single-char advances
    var singleAdv: [UInt32: Double] = [:]
    var chars: [(UInt32, String)] = []
    for cp in kernCps {
        if let u = glyphAdvanceUnits(cp, font: f, size: CGFloat(size)) {
            singleAdv[cp] = u
            chars.append((cp, String(UnicodeScalar(cp)!)))
        }
    }
    var pairs: [[Any]] = []
    for (cp1, s1) in chars {
        let a1 = singleAdv[cp1]!
        for (cp2, s2) in chars {
            let a2 = singleAdv[cp2]!
            let w = ctLineWidth(s1 + s2, font: f) / sz * unitsPerEm
            let k = w - (a1 + a2)
            if abs(k) >= threshold {
                pairs.append([Int(cp1), Int(cp2), Int(k.rounded())])
            }
        }
    }
    return pairs
}

let kernRoman17_400 = measureKerning(size: 17, weight: .regular, italic: false)
let kernRoman17_700 = measureKerning(size: 17, weight: .bold, italic: false)
let kernRoman28_400 = measureKerning(size: 28, weight: .regular, italic: false)
let kernRoman28_700 = measureKerning(size: 28, weight: .bold, italic: false)
let kernItalic17_400 = measureKerning(size: 17, weight: .regular, italic: true)
let kernItalic28_400 = measureKerning(size: 28, weight: .regular, italic: true)

// Also check how accented Latin-1 letters inherit kerning from their base ASCII letter
// by measuring a sample of accented pairs.
var accentedKernCheck: [[String: Any]] = []
for (pair, basePair) in [("ÁV", "AV"), ("Tö", "To"), ("Và", "Va"), ("Wé", "We"), ("P.", "P.")] {
    let w1 = ctLineWidth(pair, font: ref17) / 17.0 * unitsPerEm
    let sum1 = pair.unicodeScalars.map { glyphAdvanceUnits($0.value, font: ref17, size: 17)! }.reduce(0, +)
    let w2 = ctLineWidth(basePair, font: ref17) / 17.0 * unitsPerEm
    let sum2 = basePair.unicodeScalars.map { glyphAdvanceUnits($0.value, font: ref17, size: 17)! }.reduce(0, +)
    accentedKernCheck.append([
        "pair": pair, "kern": Int((w1 - sum1).rounded()),
        "base": basePair, "baseKern": Int((w2 - sum2).rounded()),
    ])
}

// 5. Measure other designs: monospaced, rounded, serif (named and characterized across sizes & weights).
func measureDesign(_ design: UIFontDescriptor.SystemDesign) -> [String: Any] {
    let f17 = makeFont(size: 17, weight: .regular, design: design)
    let f28 = makeFont(size: 28, weight: .regular, design: design)
    let ps17 = CTFontCopyPostScriptName(f17 as CTFont) as String
    let ps28 = CTFontCopyPostScriptName(f28 as CTFont) as String
    var sampleSizes: [[String: Any]] = []
    for sz in [11, 12, 13, 15, 17, 20, 22, 28, 34, 48, 60] {
        let f = makeFont(size: CGFloat(sz), weight: .regular, design: design)
        sampleSizes.append([
            "size": sz,
            "H": r2(glyphAdvanceUnits(0x48, font: f, size: CGFloat(sz)) ?? 0),
            "m": r2(glyphAdvanceUnits(0x6D, font: f, size: CGFloat(sz)) ?? 0),
            "i": r2(glyphAdvanceUnits(0x69, font: f, size: CGFloat(sz)) ?? 0),
            "space": r2(glyphAdvanceUnits(0x20, font: f, size: CGFloat(sz)) ?? 0),
            "zero": r2(glyphAdvanceUnits(0x30, font: f, size: CGFloat(sz)) ?? 0),
        ])
    }
    var byWeight17: [String: Double] = [:]
    for w in allWeights {
        let f = makeFont(size: 17, weight: w.value, design: design)
        byWeight17[String(w.css)] = r2(glyphAdvanceUnits(0x48, font: f, size: 17) ?? 0)
    }
    var ascii17: [String: Double] = [:]
    for cp in UInt32(0x20)...UInt32(0x7E) {
        if let u = glyphAdvanceUnits(cp, font: f17, size: 17) {
            ascii17[String(format: "U+%04X", cp)] = r2(u)
        }
    }
    return [
        "postScriptName17": ps17,
        "postScriptName28": ps28,
        "sizes": sampleSizes,
        "weight17_H": byWeight17,
        "ascii17": ascii17,
    ]
}

// 6. Verify ligature & combining mark widths on iOS 27.3.
var ligatures: [String: Any] = [:]
for seq in ["fi", "fl", "ff", "ffi", "ffl"] {
    let w = ctLineWidth(seq, font: ref17) / 17.0 * unitsPerEm
    let sum = seq.unicodeScalars.map { glyphAdvanceUnits($0.value, font: ref17, size: 17)! }.reduce(0, +)
    let runs = ctRunAdvances(seq, font: ref17)
    ligatures[seq] = ["glyphCount": runs.count, "widthUnits": r2(w), "sumUnits": r2(sum)]
}

// 7. Measure reference test sentences across sizes and weights (for automated verification).
let verificationPhrases = [
    "The quick brown fox jumps over the lazy dog.",
    "PACK MY BOX WITH FIVE DOZEN LIQUOR JUGS!",
    "AVATAR To Va We LT Ta Yo P. F, 0123456789",
    "$1,234.56 — €98.70 • £45.00 (50% off!)",
    "Café résumé naïve über façade — “smart quotes” & ‘apostrophes’…",
    "Wrocław Łódź Český Žlutý kůň úpěl ďábelské ódy",
    "0123456789 11:45:09 $9,876.54",
    "Typography, kerning, and line wrapping must break at the exact same words across narrow columns.",
]
var verification: [[String: Any]] = []
for phrase in verificationPhrases {
    for (sz, css, w, ital, monoDig) in [
        (11, 400, UIFont.Weight.regular, false, false),
        (12, 400, UIFont.Weight.regular, false, false),
        (13, 400, UIFont.Weight.regular, false, false),
        (15, 400, UIFont.Weight.regular, false, false),
        (17, 400, UIFont.Weight.regular, false, false),
        (17, 500, UIFont.Weight.medium, false, false),
        (17, 600, UIFont.Weight.semibold, false, false),
        (17, 700, UIFont.Weight.bold, false, false),
        (17, 400, UIFont.Weight.regular, true, false),
        (17, 400, UIFont.Weight.regular, false, true),
        (20, 400, UIFont.Weight.regular, false, false),
        (22, 400, UIFont.Weight.regular, false, false),
        (28, 400, UIFont.Weight.regular, false, false),
        (34, 400, UIFont.Weight.regular, false, false),
        (34, 700, UIFont.Weight.bold, false, false),
        (48, 400, UIFont.Weight.regular, false, false),
    ] {
        let f = makeFont(size: CGFloat(sz), weight: w, italic: ital, monospacedDigits: monoDig)
        verification.append([
            "text": phrase,
            "size": sz,
            "weight": css,
            "italic": ital,
            "tabular": monoDig,
            "width": r4(ctLineWidth(phrase, font: f)),
        ])
    }
}

// 8. Measure reference line-wrapping breaks using CTTypesetter.
func measureWrapLines(_ text: String, width: Double, font: UIFont) -> [String] {
    let attr = NSAttributedString(string: text, attributes: [.font: font])
    let typesetter = CTTypesetterCreateWithAttributedString(attr)
    let ns = text as NSString
    let total = ns.length
    var start = 0
    var lines: [String] = []
    while start < total {
        let count = CTTypesetterSuggestLineBreak(typesetter, start, width)
        guard count > 0 else { break }
        let slice = ns.substring(with: NSRange(location: start, length: count))
        lines.append(slice.trimmingCharacters(in: .whitespaces))
        start += count
    }
    return lines
}

let wrapCases: [(String, Double, Int, Int, UIFont.Weight)] = [
    ("Typography, kerning, and line wrapping must break at the exact same words across narrow columns.", 160, 17, 400, .regular),
    ("Typography, kerning, and line wrapping must break at the exact same words across narrow columns.", 220, 17, 400, .regular),
    ("Typography, kerning, and line wrapping must break at the exact same words across narrow columns.", 180, 17, 600, .semibold),
    ("The quick brown fox jumps over the lazy dog while 1,234.56 widgets travel through narrow boxes.", 150, 13, 400, .regular),
    ("The quick brown fox jumps over the lazy dog while 1,234.56 widgets travel through narrow boxes.", 190, 15, 400, .regular),
    ("Large display titles should wrap cleanly at the exact same word boundaries on every screen.", 240, 28, 400, .regular),
    ("Large display titles should wrap cleanly at the exact same word boundaries on every screen.", 260, 34, 700, .bold),
    ("AVATAR To Va We LT Ta Yo P. F, — “smart quotes” & €98.70 in one wrapped paragraph.", 170, 17, 400, .regular),
]
var wrapping: [[String: Any]] = []
for (text, width, sz, css, w) in wrapCases {
    let f = makeFont(size: CGFloat(sz), weight: w)
    wrapping.append([
        "text": text,
        "width": width,
        "size": sz,
        "weight": css,
        "lines": measureWrapLines(text, width: width, font: f),
    ])
}

let output: [String: Any] = [
    "systemVersion": UIDevice.current.systemVersion,
    "unitsPerEm": Int(unitsPerEm),
    "codepointCount": nativeCps.count,
    "sizes": sizeTable,
    "roman": romanData,
    "italic": italicData,
    "kerning": [
        "roman_17_400": kernRoman17_400,
        "roman_17_700": kernRoman17_700,
        "roman_28_400": kernRoman28_400,
        "roman_28_700": kernRoman28_700,
        "italic_17_400": kernItalic17_400,
        "italic_28_400": kernItalic28_400,
        "accentedSample": accentedKernCheck,
    ],
    "designs": [
        "monospaced": measureDesign(.monospaced),
        "rounded": measureDesign(.rounded),
        "serif": measureDesign(.serif),
    ],
    "ligatures": ligatures,
    "verification": verification,
    "wrapping": wrapping,
]

let json = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
FileHandle.standardOutput.write(json)
FileHandle.standardOutput.write(Data([0x0A]))
