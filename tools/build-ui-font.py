#!/usr/bin/env python3
"""Builds deterministic, metric-matched system UI fonts (Roman and Italic) for the
Flutter backend from Inter v4.1 (SIL OFL 1.1) and the iOS width/kerning table in
tools/ios-font-metrics.json.

Every glyph's outline comes from Inter v4.1 (renamed to HostUISans per OFL 1.1).
Advance widths (hmtx + HVAR across wght 100..900, opsz 17..28, and TRAK -30..120),
tabular digits (tnum), alternate six and nine (cv03, cv04), and kerning (GPOS) are set from the measured iOS table,
with each glyph centered in its new advance box. Characters outside the Latin,
punctuation, currency, and combining-mark subset are omitted so Flutter falls
back to the system font for CJK, Arabic, emoji, and other scripts.

Usage:
    tools/build-ui-font.py [--download]
"""
import argparse
import hashlib
import json
import os
import sys
import unicodedata
import urllib.request
import zipfile
from collections import defaultdict

from fontTools import subset as ft_subset
from fontTools.ttLib import TTFont, newTable
from fontTools.ttLib.tables import otTables
from fontTools.ttLib.tables._f_v_a_r import Axis
from fontTools.varLib import instancer
from fontTools.varLib.builder import (
    buildDeltaSetIndexMap,
    buildVarData,
    buildVarRegion,
    buildVarRegionList,
)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
METRICS_PATH = os.path.join(ROOT, "tools", "ios-font-metrics.json")
CACHE_DIR = os.path.join(ROOT, ".build", "fonts")
INTER_DIR = os.path.join(CACHE_DIR, "inter-4.1")
OUT_DIR = os.path.join(ROOT, "flutter", "fonts")

INTER_VERSION = "4.1"
INTER_URL = "https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip"
INTER_ZIP_SHA256 = "9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e"
INTER_SOURCES = {
    "roman": (
        "InterVariable.ttf",
        "4989b125924991b90d05b2d16e0e388c48f7d5bb8b30539bbf9c755278d0ccaf",
        "HostUISans.ttf",
        "HostUISans",
        "Regular",
        "HostUISans",
    ),
    "italic": (
        "InterVariable-Italic.ttf",
        "d6f1f6a172d9e588438db9f986fd5cfad7b30f644374080a8a9d4d91e344586f",
        "HostUISans-Italic.ttf",
        "HostUISans",
        "Italic",
        "HostUISans-Italic",
    ),
}

# Fixed timestamp (2026-01-01 00:00:00 UTC in Mac epoch seconds since 1904-01-01)
# so repeated runs always emit identical bytes.
FIXED_TIMESTAMP = 3850070400

WEIGHTS = [100, 200, 300, 400, 500, 600, 700, 800, 900]
TRAK_MIN = -30.0
TRAK_MAX = 120.0

# SF Pro vertical metrics at 2048 UPM (matching SystemLines in flutter/lib/src/text.dart)
IOS_ASCENT = 1950
IOS_DESCENT = -494
IOS_LINE_GAP = 0

DIGIT_NAMES = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def ensure_inter_sources(allow_download=False):
    os.makedirs(INTER_DIR, exist_ok=True)
    needed = [
        (os.path.join(INTER_DIR, fname), digest)
        for fname, digest, *_ in INTER_SOURCES.values()
    ]
    if all(os.path.exists(p) and sha256_file(p) == d for p, d in needed):
        return
    zip_path = os.path.join(CACHE_DIR, f"Inter-{INTER_VERSION}.zip")
    if not os.path.exists(zip_path):
        if not allow_download:
            sys.exit(
                f"Missing {zip_path}. Re-run with --download to fetch Inter v{INTER_VERSION}."
            )
        print(f"Downloading {INTER_URL} ...")
        urllib.request.urlretrieve(INTER_URL, zip_path)
    got_zip = sha256_file(zip_path)
    if got_zip != INTER_ZIP_SHA256:
        sys.exit(f"SHA-256 mismatch for {zip_path}: got {got_zip}, expected {INTER_ZIP_SHA256}")
    with zipfile.ZipFile(zip_path) as zf:
        for fname, *_ in INTER_SOURCES.values():
            zf.extract(fname, INTER_DIR)
        zf.extract("LICENSE.txt", INTER_DIR)
    for path, digest in needed:
        got = sha256_file(path)
        if got != digest:
            sys.exit(f"SHA-256 mismatch for {path}: got {got}, expected {digest}")


def apply_avar(value, axis, segments):
    """Maps a user-space axis value to post-avar normalized coordinate [-1, 1]."""
    if value < axis.defaultValue:
        u = (value - axis.defaultValue) / (axis.defaultValue - axis.minValue)
    elif value > axis.defaultValue:
        u = (value - axis.defaultValue) / (axis.maxValue - axis.defaultValue)
    else:
        u = 0.0
    u = max(-1.0, min(1.0, u))
    if not segments:
        return u
    pts = sorted(segments.items())
    if u <= pts[0][0]:
        return pts[0][1]
    if u >= pts[-1][0]:
        return pts[-1][1]
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        if x0 <= u <= x1:
            if x1 == x0:
                return y1
            return y0 + (u - x0) / (x1 - x0) * (y1 - y0)
    return u


def trim_tnum_to_digits_only(tt):
    """On iOS, monospacedDigitSystemFont only changes digits 0..9, not punctuation."""
    if "GSUB" not in tt:
        return
    gsub = tt["GSUB"].table
    digit_set = set(DIGIT_NAMES) | {"six.ss01", "nine.ss01"}
    for fr in gsub.FeatureList.FeatureRecord:
        if fr.FeatureTag != "tnum":
            continue
        for li in fr.Feature.LookupListIndex:
            lk = gsub.LookupList.Lookup[li]
            for st in lk.SubTable:
                if hasattr(st, "mapping"):
                    st.mapping = {k: v for k, v in st.mapping.items() if k in digit_set}


def subset_font(src_path, target_unicodes):
    """Subsets Inter Variable to target codepoints and needed OpenType features."""
    tt = TTFont(src_path, recalcTimestamp=False)
    trim_tnum_to_digits_only(tt)
    options = ft_subset.Options()
    options.layout_features = ["ccmp", "locl", "tnum", "cv03", "cv04", "mark", "mkmk"]
    options.hinting = False
    options.desubroutinize = True
    options.notdef_glyph = True
    options.notdef_outline = True
    options.name_IDs = ["*"]
    options.name_legacy = True
    options.name_languages = [0x0409]
    options.drop_tables += ["DSIG", "meta", "MVAR"]
    options.recalc_timestamp = False
    options.retain_gids = False
    subsetter = ft_subset.Subsetter(options=options)
    subsetter.populate(unicodes=sorted(target_unicodes))
    subsetter.subset(tt)
    return tt


def restrict_opsz_and_add_trak(tt):
    """Restricts opsz to 17..28 (with SF Pro's avar curve) and adds the TRAK axis."""
    # Restrict Inter's opsz (14..32) to 17..28 with default 17.
    instancer.instantiateVariableFont(
        tt,
        {"opsz": (17.0, 17.0, 28.0)},
        inplace=True,
        optimize=True,
    )
    # Set SF Pro's exact optical-size avar curve on opsz (17..28):
    #   opsz 17 -> 0.0, opsz 19 (2/11) -> 1/11, opsz 24 (7/11) -> 9/11, opsz 28 -> 1.0
    if "avar" not in tt:
        tt["avar"] = newTable("avar")
        tt["avar"].segments = {}
    tt["avar"].segments["opsz"] = {
        -1.0: -1.0,
        0.0: 0.0,
        round(2.0 / 11.0, 6): round(1.0 / 11.0, 6),
        round(7.0 / 11.0, 6): round(9.0 / 11.0, 6),
        1.0: 1.0,
    }
    # Add TRAK axis (-30..120, default 0) for size-dependent tracking in 2048-UPM units.
    name_table = tt["name"]
    trak_name_id = max((r.nameID for r in name_table.names), default=256) + 1
    name_table.setName("Tracking", trak_name_id, 3, 1, 0x0409)
    name_table.setName("Tracking", trak_name_id, 1, 0, 0)

    trak_axis = Axis()
    trak_axis.axisTag = "TRAK"
    trak_axis.minValue = TRAK_MIN
    trak_axis.defaultValue = 0.0
    trak_axis.maxValue = TRAK_MAX
    trak_axis.flags = 0x0001  # HIDDEN_AXIS
    trak_axis.axisNameID = trak_name_id
    tt["fvar"].axes.append(trak_axis)
    tt["avar"].segments["TRAK"] = {-1.0: -1.0, 0.0: 0.0, 1.0: 1.0}

    # Update fvar named instances to include TRAK=0.0.
    for inst in tt["fvar"].instances:
        inst.coordinates["TRAK"] = 0.0

    # Update STAT table if present so it matches fvar cleanly, or drop STAT
    # (Skia/FreeType do not require STAT and dropping it avoids axis-index drift).
    if "STAT" in tt:
        del tt["STAT"]

    # Pad any existing VarRegionList in GDEF (used by mark/mkmk anchors) with a
    # neutral (0, 0, 0) axis coordinate for TRAK so axis counts match fvar.
    if "GDEF" in tt and getattr(tt["GDEF"].table, "VarStore", None) is not None:
        vrl = tt["GDEF"].table.VarStore.VarRegionList
        vrl.RegionAxisCount = len(tt["fvar"].axes)
        for region in vrl.Region:
            while len(region.VarRegionAxis) < vrl.RegionAxisCount:
                coord = otTables.VarRegionAxis()
                coord.StartCoord = 0.0
                coord.PeakCoord = 0.0
                coord.EndCoord = 0.0
                region.VarRegionAxis.append(coord)


def shift_glyphs_and_set_hmtx(tt, target_adv_17_400, zero_width_glyphs):
    """Sets hmtx to target_adv_17_400 and centers each glyph in its new width."""
    glyf = tt["glyf"]
    hmtx = tt["hmtx"].metrics
    shifts = {}

    for gname in tt.getGlyphOrder():
        if gname not in target_adv_17_400:
            shifts[gname] = 0
            continue
        old_adv, old_lsb = hmtx[gname]
        new_adv = int(round(target_adv_17_400[gname]))
        if gname in zero_width_glyphs or new_adv == 0:
            hmtx[gname] = (0, old_lsb)
            shifts[gname] = 0
            continue
        shift = int(round((new_adv - old_adv) / 2.0))
        shifts[gname] = shift

    # 1. Shift simple glyph outlines.
    for gname, shift in shifts.items():
        if shift == 0:
            continue
        g = glyf[gname]
        if g.numberOfContours > 0:
            coords, end_pts, flags = g.getCoordinates(glyf)
            coords.translate((shift, 0))
            g.coordinates = coords
            g.recalcBounds(glyf)

    # 2. Adjust composite glyph component offsets so components stay aligned
    #    relative to each other while the whole composite moves by shifts[gname].
    for gname in tt.getGlyphOrder():
        g = glyf[gname]
        if not g.isComposite():
            continue
        g_shift = shifts.get(gname, 0)
        changed = False
        for comp in g.components:
            c_shift = shifts.get(comp.glyphName, 0)
            delta = g_shift - c_shift
            if delta != 0 and hasattr(comp, "x"):
                comp.x += delta
                changed = True
        if changed:
            g.recalcBounds(glyf)

    # 3. Update hmtx advance widths and LSBs.
    for gname in tt.getGlyphOrder():
        if gname not in target_adv_17_400:
            continue
        old_adv, old_lsb = hmtx[gname]
        new_adv = int(round(target_adv_17_400[gname]))
        if gname in zero_width_glyphs or new_adv == 0:
            hmtx[gname] = (0, old_lsb)
            continue
        g = glyf[gname]
        if g.numberOfContours != 0:
            g.recalcBounds(glyf)
            new_lsb = g.xMin
        else:
            new_lsb = 0
        hmtx[gname] = (new_adv, new_lsb)

    # 4. Shift GPOS MarkBasePos / MarkLigPos base anchors so combining marks
    #    stay centered over their shifted base glyphs.
    if "GPOS" in tt and tt["GPOS"].table.LookupList:
        for lk in tt["GPOS"].table.LookupList.Lookup:
            if lk.LookupType == 4:  # MarkBasePos
                for st in lk.SubTable:
                    for gname, rec in zip(st.BaseCoverage.glyphs, st.BaseArray.BaseRecord):
                        s = shifts.get(gname, 0)
                        if s == 0:
                            continue
                        for anchor in rec.BaseAnchor:
                            if anchor is not None:
                                anchor.XCoordinate += s
            elif lk.LookupType == 5:  # MarkLigPos
                for st in lk.SubTable:
                    for gname, lig in zip(st.LigatureCoverage.glyphs, st.LigatureArray.LigatureAttach):
                        s = shifts.get(gname, 0)
                        if s == 0:
                            continue
                        for comp_rec in lig.ComponentRecord:
                            for anchor in comp_rec.LigatureAnchor:
                                if anchor is not None:
                                    anchor.XCoordinate += s


def build_hvar(tt, adv_by_size_weight, zero_width_glyphs):
    """Builds an exact 3-axis HVAR table covering all 9 weights, opsz 17..28, and TRAK."""
    axes = {a.axisTag: a for a in tt["fvar"].axes}
    axis_order = [a.axisTag for a in tt["fvar"].axes]
    avar = tt["avar"].segments

    # Post-avar normalized coordinates for the 9 CSS weights.
    w_coords = [apply_avar(float(w), axes["wght"], avar.get("wght")) for w in WEIGHTS]
    # Indices of non-default weights (all except 400 at index 3).
    non_default_idx = [i for i, w in enumerate(WEIGHTS) if w != 400]

    def make_region(opsz_t, wght_t, trak_t):
        return {"opsz": opsz_t, "wght": wght_t, "TRAK": trak_t}

    def wght_hat(idx):
        lo = w_coords[idx - 1] if idx > 0 else -1.0
        pk = w_coords[idx]
        hi = w_coords[idx + 1] if idx + 1 < len(w_coords) else 1.0
        return (lo, pk, hi)

    regions = []
    # 0..7: 1D wght hats (active across all opsz & TRAK)
    for idx in non_default_idx:
        regions.append(make_region((0.0, 0.0, 0.0), wght_hat(idx), (0.0, 0.0, 0.0)))
    # 8: base opsz=28 (active across all wght & TRAK)
    regions.append(make_region((0.0, 1.0, 1.0), (0.0, 0.0, 0.0), (0.0, 0.0, 0.0)))
    # 9..16: 2D (wght, opsz=28) cross terms
    for idx in non_default_idx:
        regions.append(make_region((0.0, 1.0, 1.0), wght_hat(idx), (0.0, 0.0, 0.0)))
    # 17..18: 1D TRAK (-30 and +120)
    regions.append(make_region((0.0, 0.0, 0.0), (0.0, 0.0, 0.0), (-1.0, -1.0, 0.0)))
    regions.append(make_region((0.0, 0.0, 0.0), (0.0, 0.0, 0.0), (0.0, 1.0, 1.0)))

    region_list = buildVarRegionList(regions, axis_order)
    num_regions = len(regions)

    glyph_order = tt.getGlyphOrder()
    items = []
    index_map = {}
    row_to_idx = {}

    for gname in glyph_order:
        if gname in zero_width_glyphs or gname not in adv_by_size_weight[17][400]:
            row = tuple([0] * num_regions)
        else:
            a17_400 = adv_by_size_weight[17][400][gname]
            a28_400 = adv_by_size_weight[28][400][gname]
            d_opsz_400 = a28_400 - a17_400
            deltas = []
            # 0..7: wght at opsz=17
            for idx in non_default_idx:
                w = WEIGHTS[idx]
                deltas.append(int(round(adv_by_size_weight[17][w][gname] - a17_400)))
            # 8: opsz=28 at wght=400
            deltas.append(int(round(d_opsz_400)))
            # 9..16: cross-term (opsz=28 vs opsz=17) relative to wght=400
            for idx in non_default_idx:
                w = WEIGHTS[idx]
                d_opsz_w = adv_by_size_weight[28][w][gname] - adv_by_size_weight[17][w][gname]
                deltas.append(int(round(d_opsz_w - d_opsz_400)))
            # 17..18: TRAK (-30, +120)
            deltas.append(int(round(TRAK_MIN)))
            deltas.append(int(round(TRAK_MAX)))
            row = tuple(deltas)

        if row not in row_to_idx:
            row_to_idx[row] = len(items)
            items.append(list(row))
        index_map[gname] = row_to_idx[row]

    var_data = buildVarData(list(range(num_regions)), items, optimize=True)
    var_store = otTables.VarStore()
    var_store.Format = 1
    var_store.VarRegionList = region_list
    var_store.VarData = [var_data]
    var_store.VarDataCount = 1

    hvar = newTable("HVAR")
    table = otTables.HVAR()
    table.Version = 0x00010000
    table.VarStore = var_store
    adv_map = otTables.VarIdxMap()
    adv_map.mapping = index_map
    table.AdvWidthMap = adv_map
    table.LsbMap = None
    table.RsbMap = None
    hvar.table = table
    tt["HVAR"] = hvar


def build_gpos_kerning(tt, kern_17_400, kern_17_700, kern_28_400, kern_28_700):
    """Appends variable GPOS kerning (opsz 17..28 x wght 400..700) to GPOS."""
    cmap = tt.getBestCmap()

    def to_glyph_map(raw_pairs):
        out = {}
        for cp1, cp2, val in raw_pairs:
            g1, g2 = cmap.get(cp1), cmap.get(cp2)
            if g1 and g2:
                left = (g1, g1 + ".ss01") if g1 in ("six", "nine") else (g1,)
                right = (g2, g2 + ".ss01") if g2 in ("six", "nine") else (g2,)
                for first in left:
                    for second in right:
                        out[(first, second)] = int(val)
        return out

    m17_4 = to_glyph_map(kern_17_400)
    m17_7 = to_glyph_map(kern_17_700) if kern_17_700 else m17_4
    m28_4 = to_glyph_map(kern_28_400) if kern_28_400 else m17_4
    m28_7 = to_glyph_map(kern_28_700) if kern_28_700 else m28_4

    # Inherit kerning for accented Latin-1 / Latin Extended-A letters whose NFD
    # base (or Latin stroke/bar base like Ł/ł, Ø/ø, Đ/đ) is an ASCII letter.
    overhang_left = {cmap.get(ord(c)) for c in "TVWYFP"} - {None}
    extra_bases = {
        0x0141: "L", 0x0142: "l",  # Ł, ł
        0x00D8: "O", 0x00F8: "o",  # Ø, ø
        0x0110: "D", 0x0111: "d",  # Đ, đ
    }
    base_to_accented = defaultdict(list)
    for cp, gname in cmap.items():
        if cp in extra_bases:
            base_g = cmap.get(ord(extra_bases[cp]))
            if base_g:
                base_to_accented[base_g].append((gname, extra_bases[cp].islower(), False))
        elif 0x00C0 <= cp <= 0x017F:
            decomp = unicodedata.normalize("NFD", chr(cp))
            if len(decomp) >= 2 and ord(decomp[0]) < 0x80:
                base_g = cmap.get(ord(decomp[0]))
                if base_g:
                    base_to_accented[base_g].append((gname, decomp[0].islower(), True))

    def expand_accented(m):
        expanded = dict(m)
        for (g1, g2), val in list(m.items()):
            for acc1, _, _ in base_to_accented.get(g1, ()):
                expanded.setdefault((acc1, g2), val)
            for acc2, is_lower, has_top_mark in base_to_accented.get(g2, ()):
                adj = int(round(val * 0.8)) if (is_lower and has_top_mark and g1 in overhang_left) else val
                expanded.setdefault((g1, acc2), adj)
        return expanded

    m17_4 = expand_accented(m17_4)
    m17_7 = expand_accented(m17_7)
    m28_4 = expand_accented(m28_4)
    m28_7 = expand_accented(m28_7)

    all_pairs = sorted(set(m17_4) | set(m17_7) | set(m28_4) | set(m28_7))
    if not all_pairs:
        return

    # Append kerning VarRegions to GDEF.VarStore (or create one).
    if "GDEF" not in tt:
        tt["GDEF"] = newTable("GDEF")
        tt["GDEF"].table = otTables.GDEF()
        tt["GDEF"].table.Version = 0x00010003
    gdef = tt["GDEF"].table
    if gdef.Version < 0x00010003:
        gdef.Version = 0x00010003

    axes = {a.axisTag: a for a in tt["fvar"].axes}
    axis_order = [a.axisTag for a in tt["fvar"].axes]
    w700 = apply_avar(700.0, axes["wght"], tt["avar"].segments.get("wght"))

    def reg(opsz_t, wght_t):
        return buildVarRegion({"opsz": opsz_t, "wght": wght_t, "TRAK": (0.0, 0.0, 0.0)}, axis_order)

    kern_regions = [
        reg((0.0, 0.0, 0.0), (0.0, w700, 1.0)),
        reg((0.0, 0.0, 0.0), (w700, 1.0, 1.0)),
        reg((0.0, 1.0, 1.0), (0.0, 0.0, 0.0)),
        reg((0.0, 1.0, 1.0), (0.0, w700, 1.0)),
        reg((0.0, 1.0, 1.0), (w700, 1.0, 1.0)),
    ]

    if getattr(gdef, "VarStore", None) is None:
        vs = otTables.VarStore()
        vs.Format = 1
        vs.VarRegionList = buildVarRegionList([], axis_order)
        vs.VarData = []
        vs.VarDataCount = 0
        gdef.VarStore = vs
    vs = gdef.VarStore
    base_reg_idx = len(vs.VarRegionList.Region)
    vs.VarRegionList.Region.extend(kern_regions)
    vs.VarRegionList.RegionCount = len(vs.VarRegionList.Region)
    kern_reg_indices = list(range(base_reg_idx, base_reg_idx + len(kern_regions)))

    delta_items = []
    delta_to_inner = {}
    pair_values = {}
    for pair in all_pairs:
        v17_4 = m17_4.get(pair, 0)
        v17_7 = m17_7.get(pair, 0)
        v28_4 = m28_4.get(pair, 0)
        v28_7 = m28_7.get(pair, 0)
        dw = v17_7 - v17_4
        do = v28_4 - v17_4
        dwo = (v28_7 - v28_4) - dw
        row = (dw, dw, do, dwo, dwo)
        if any(x != 0 for x in row):
            if row not in delta_to_inner:
                delta_to_inner[row] = len(delta_items)
                delta_items.append(list(row))
            inner = delta_to_inner[row]
        else:
            inner = None
        if v17_4 != 0 or inner is not None:
            pair_values[pair] = (v17_4, inner)

    outer_idx = len(vs.VarData)
    if delta_items:
        vs.VarData.append(buildVarData(kern_reg_indices, delta_items, optimize=True))
        vs.VarDataCount = len(vs.VarData)

    # Compress identical left/right kerning signatures into PairPos Format 2 classes.
    glyph_id = {g: i for i, g in enumerate(tt.getGlyphOrder())}
    left_sigs = defaultdict(list)
    right_sigs = defaultdict(list)
    for (g1, g2), val in pair_values.items():
        left_sigs[g1].append((g2, val))
        right_sigs[g2].append((g1, val))

    left_groups = defaultdict(list)
    for g1 in sorted(left_sigs, key=lambda g: glyph_id[g]):
        sig = tuple(sorted(left_sigs[g1], key=lambda item: glyph_id[item[0]]))
        left_groups[sig].append(g1)

    class1_map = {}
    class1_rep = []
    for c_idx, sig in enumerate(sorted(left_groups, key=lambda s: glyph_id[left_groups[s][0]])):
        glyphs = left_groups[sig]
        class1_rep.append(glyphs[0])
        for g in glyphs:
            class1_map[g] = c_idx

    right_groups = defaultdict(list)
    for g2 in sorted(right_sigs, key=lambda g: glyph_id[g]):
        sig = tuple(sorted(
            {(class1_map[g1], val) for g1, val in right_sigs[g2]},
            key=lambda item: item[0],
        ))
        right_groups[sig].append(g2)

    class2_map = {}
    class2_rep = [None]  # class 0 = unkerned glyphs
    for c_idx, sig in enumerate(sorted(right_groups, key=lambda s: glyph_id[right_groups[s][0]]), start=1):
        glyphs = right_groups[sig]
        class2_rep.append(glyphs[0])
        for g in glyphs:
            class2_map[g] = c_idx

    has_device = bool(delta_items)
    subtable = otTables.PairPos()
    subtable.Format = 2
    cov = otTables.Coverage()
    cov.glyphs = sorted(class1_map.keys(), key=lambda g: glyph_id[g])
    subtable.Coverage = cov
    subtable.ValueFormat1 = 0x0004 | (0x0040 if has_device else 0)
    subtable.ValueFormat2 = 0

    cd1 = otTables.ClassDef()
    cd1.classDefs = {g: c for g, c in class1_map.items() if c != 0}
    subtable.ClassDef1 = cd1
    cd2 = otTables.ClassDef()
    cd2.classDefs = dict(class2_map)
    subtable.ClassDef2 = cd2
    subtable.Class1Count = len(class1_rep)
    subtable.Class2Count = len(class2_rep)
    subtable.Class1Record = []

    for c1, rep1 in enumerate(class1_rep):
        c1_rec = otTables.Class1Record()
        c1_rec.Class2Record = []
        for c2, rep2 in enumerate(class2_rep):
            c2_rec = otTables.Class2Record()
            vr = otTables.ValueRecord()
            val = pair_values.get((rep1, rep2)) if rep2 is not None else None
            if val is not None:
                base_val, inner = val
                vr.XAdvance = base_val
                if has_device:
                    if inner is not None:
                        dev = otTables.Device()
                        dev.DeltaFormat = 0x8000
                        dev.StartSize = outer_idx
                        dev.EndSize = inner
                        vr.XAdvDevice = dev
                    else:
                        vr.XAdvDevice = None
            else:
                vr.XAdvance = 0
                if has_device:
                    vr.XAdvDevice = None
            c2_rec.Value1 = vr
            c1_rec.Class2Record.append(c2_rec)
        subtable.Class1Record.append(c1_rec)

    # Attach PairPos lookup to GPOS 'kern' feature for all scripts/langsys.
    gpos = tt["GPOS"].table
    lookup = otTables.Lookup()
    lookup.LookupType = 2
    lookup.LookupFlag = 0
    lookup.SubTable = [subtable]
    lookup.SubTableCount = 1
    lookup_idx = len(gpos.LookupList.Lookup)
    gpos.LookupList.Lookup.append(lookup)
    gpos.LookupList.LookupCount = len(gpos.LookupList.Lookup)

    feat_rec = otTables.FeatureRecord()
    feat_rec.FeatureTag = "kern"
    feat_rec.Feature = otTables.Feature()
    feat_rec.Feature.FeatureParams = None
    feat_rec.Feature.LookupListIndex = [lookup_idx]
    feat_rec.Feature.LookupCount = 1
    feat_idx = len(gpos.FeatureList.FeatureRecord)
    gpos.FeatureList.FeatureRecord.append(feat_rec)
    gpos.FeatureList.FeatureCount = len(gpos.FeatureList.FeatureRecord)

    for script_rec in gpos.ScriptList.ScriptRecord:
        script = script_rec.Script
        if script.DefaultLangSys is not None:
            script.DefaultLangSys.FeatureIndex.append(feat_idx)
            script.DefaultLangSys.FeatureCount = len(script.DefaultLangSys.FeatureIndex)
        for lang_rec in script.LangSysRecord:
            lang_rec.LangSys.FeatureIndex.append(feat_idx)
            lang_rec.LangSys.FeatureCount = len(lang_rec.LangSys.FeatureIndex)


def set_vertical_metrics_and_names(tt, family, subfamily, ps_name, is_italic):
    """Sets iOS-matched vertical metrics and clean renamed OFL-1.1 metadata."""
    tt["hhea"].ascent = IOS_ASCENT
    tt["hhea"].descent = IOS_DESCENT
    tt["hhea"].lineGap = IOS_LINE_GAP

    os2 = tt["OS/2"]
    os2.sTypoAscender = IOS_ASCENT
    os2.sTypoDescender = IOS_DESCENT
    os2.sTypoLineGap = IOS_LINE_GAP
    os2.usWinAscent = IOS_ASCENT
    os2.usWinDescent = -IOS_DESCENT
    os2.fsSelection |= 1 << 7  # USE_TYPO_METRICS
    if is_italic:
        os2.fsSelection |= 1 << 0  # ITALIC
        os2.fsSelection &= ~(1 << 6)
    else:
        os2.fsSelection &= ~(1 << 0)
        os2.fsSelection |= 1 << 6  # REGULAR

    head = tt["head"]
    head.created = FIXED_TIMESTAMP
    head.modified = FIXED_TIMESTAMP

    # Rename font completely (never keep the upstream name "Inter").
    full_name = family if subfamily == "Regular" else f"{family} {subfamily}"
    copyright_str = (
        "Copyright (c) 2016 The Inter Project Authors (https://github.com/rsms/inter); "
        "metric-matched derivative (HostUISans)"
    )
    license_str = "This Font Software is licensed under the SIL Open Font License, Version 1.1."
    license_url = "https://scripts.sil.org/OFL"

    name_table = tt["name"]
    # Keep variation axis/instance names (nameID >= 256), replace standard IDs 0..17.
    name_table.names = [r for r in name_table.names if r.nameID >= 256]
    entries = {
        0: copyright_str,
        1: family,
        2: subfamily,
        3: f"1.0;{ps_name}",
        4: full_name,
        5: "Version 1.000",
        6: ps_name,
        9: "The Inter Project Authors; modified for iOS-matched horizontal metrics",
        11: "https://github.com/rsms/inter",
        13: license_str,
        14: license_url,
        16: family,
        17: subfamily,
    }
    for name_id, text in sorted(entries.items()):
        name_table.setName(text, name_id, 3, 1, 0x0409)
        name_table.setName(text, name_id, 1, 0, 0)


def build_one(style_key, metrics):
    src_name, expected_sha, out_name, family, subfamily, ps_name = INTER_SOURCES[style_key]
    src_path = os.path.join(INTER_DIR, src_name)
    got_sha = sha256_file(src_path)
    if got_sha != expected_sha:
        sys.exit(f"SHA-256 mismatch for {src_path}: got {got_sha}, expected {expected_sha}")

    style_metrics = metrics[style_key]
    adv17_400_cp = style_metrics["17"]["advances"]["400"]
    target_unicodes = {int(k[2:], 16) for k in adv17_400_cp}

    tt = subset_font(src_path, target_unicodes)
    restrict_opsz_and_add_trak(tt)

    cmap = tt.getBestCmap()

    # Map glyph names -> iOS measured advances for each (size, weight).
    adv_by_size_weight = {17: {w: {} for w in WEIGHTS}, 28: {w: {} for w in WEIGHTS}}
    zero_width_glyphs = set()

    for sz in (17, 28):
        for w in WEIGHTS:
            cp_map = style_metrics[str(sz)]["advances"][str(w)]
            tab_digits = style_metrics[str(sz)]["tabularDigits"][str(w)]
            dest = adv_by_size_weight[sz][w]
            for cp_hex, val in cp_map.items():
                cp = int(cp_hex[2:], 16)
                gname = cmap.get(cp)
                if gname is None:
                    continue
                dest[gname] = val
                if sz == 17 and w == 400 and val == 0.0:
                    zero_width_glyphs.add(gname)
            # Map tabular digit glyphs zero.tf..nine.tf to measured monospacedDigit widths.
            for d_idx, d_name in enumerate(DIGIT_NAMES):
                tf_name = f"{d_name}.tf"
                if tf_name in tt["hmtx"].metrics:
                    dest[tf_name] = tab_digits[d_idx]
            # The stylistic forms change the outline, never the advance.
            for base in ("six", "nine", "six.tf", "nine.tf"):
                dest[base + ".ss01"] = dest[base]

    # Mark all combining marks (Unicode category Mn) and non-mapped zero-width glyphs.
    for cp, gname in cmap.items():
        if unicodedata.category(chr(cp)) in ("Mn", "Me", "Cf"):
            zero_width_glyphs.add(gname)

    shift_glyphs_and_set_hmtx(tt, adv_by_size_weight[17][400], zero_width_glyphs)
    build_hvar(tt, adv_by_size_weight, zero_width_glyphs)

    kern = metrics["kerning"]
    if style_key == "roman":
        build_gpos_kerning(
            tt,
            kern["roman_17_400"],
            kern["roman_17_700"],
            kern["roman_28_400"],
            kern["roman_28_700"],
        )
    else:
        build_gpos_kerning(
            tt,
            kern["italic_17_400"],
            kern["italic_17_400"],
            kern["italic_28_400"],
            kern["italic_28_400"],
        )

    set_vertical_metrics_and_names(tt, family, subfamily, ps_name, is_italic=(style_key == "italic"))

    os.makedirs(OUT_DIR, exist_ok=True)
    out_path = os.path.join(OUT_DIR, out_name)
    tt.save(out_path, reorderTables=True)
    size_bytes = os.path.getsize(out_path)
    print(f"Wrote {os.path.relpath(out_path, ROOT)}: {size_bytes:,} bytes, sha256={sha256_file(out_path)}")
    return out_path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--download", action="store_true", help="Download Inter v4.1 if missing")
    args = parser.parse_args()

    ensure_inter_sources(allow_download=args.download)
    with open(METRICS_PATH, "r", encoding="utf-8") as f:
        metrics = json.load(f)

    build_one("roman", metrics)
    build_one("italic", metrics)


if __name__ == "__main__":
    main()
