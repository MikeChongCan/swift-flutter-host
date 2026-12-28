"""Focused tests for tools/apk-size using synthetic APK and ELF bytes."""
import importlib.machinery
import importlib.util
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tools/apk-size"
LOADER = importlib.machinery.SourceFileLoader("apk_size_tool", str(SCRIPT))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
apk_size = importlib.util.module_from_spec(SPEC)
sys.modules[LOADER.name] = apk_size
LOADER.exec_module(apk_size)


def make_elf(bits=64, load_alignment=16384):
    elf_class = 2 if bits == 64 else 1
    endian = "<"
    ident = b"\x7fELF" + bytes((elf_class, 1, 1, 0, 0)) + bytes(7)
    header_format = endian + ("16sHHIQQQIHHHHHH" if bits == 64 else "16sHHIIIIIHHHHHH")
    program_format = endian + ("IIQQQQQQ" if bits == 64 else "IIIIIIII")
    section_format = endian + ("IIQQQQIIQQ" if bits == 64 else "IIIIIIIIII")
    header_bytes = struct.calcsize(header_format)
    program_bytes = struct.calcsize(program_format)
    section_bytes = struct.calcsize(section_format)
    program_offset = header_bytes
    cursor = header_bytes + program_bytes

    specs = [
        ("", 0, 0, b"", 0),
        (".text", 1, 6, b"TEXT", 16),
        (".rodata", 1, 2, b"RODAT", 8),
        (".data", 1, 3, b"DT", 8),
        (".bss", 8, 3, b"\0" * 6, 8),
    ]
    string_table = bytearray(b"\0")
    name_offsets = {"": 0}
    for name, _, _, _, _ in specs[1:]:
        name_offsets[name] = len(string_table)
        string_table.extend(name.encode("ascii") + b"\0")
    name_offsets[".shstrtab"] = len(string_table)
    string_table.extend(b".shstrtab\0")
    specs.append((".shstrtab", 3, 0, bytes(string_table), 1))

    section_headers = []
    section_data = []
    for name, kind, flags, contents, alignment in specs:
        if not name:
            section_headers.append((0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
            continue
        size = len(contents)
        offset = cursor
        if kind != apk_size.SHT_NOBITS:
            section_data.append((offset, contents))
            cursor += size
        section_headers.append((name_offsets[name], kind, flags, 0, offset, size, 0, 0, alignment, 0))

    section_offset = (cursor + 7) & ~7
    total_size = section_offset + len(section_headers) * section_bytes
    data = bytearray(total_size)
    machine = 183 if bits == 64 else 40
    if bits == 64:
        struct.pack_into(header_format, data, 0, ident, 3, machine, 1, 0, program_offset,
                         section_offset, 0, header_bytes, program_bytes, 1,
                         section_bytes, len(section_headers), len(section_headers) - 1)
        struct.pack_into(program_format, data, program_offset, 1, 5, 0, 0, 0, cursor, cursor, load_alignment)
    else:
        struct.pack_into(header_format, data, 0, ident, 3, machine, 1, 0, program_offset,
                         section_offset, 0, header_bytes, program_bytes, 1,
                         section_bytes, len(section_headers), len(section_headers) - 1)
        struct.pack_into(program_format, data, program_offset, 1, 0, 0, 0, cursor, cursor, 5, load_alignment)
    for offset, contents in section_data:
        data[offset:offset + len(contents)] = contents
    for index, fields in enumerate(section_headers):
        struct.pack_into(section_format, data, section_offset + index * section_bytes, *fields)
    return bytes(data)


def _length8(length):
    if length < 0x80:
        return bytes((length,))
    return bytes(((length >> 8) | 0x80, length & 0xFF))


def make_binary_manifest(extract_native_libs):
    strings = ["manifest", "application", "extractNativeLibs", "false", "true", apk_size.ANDROID_NS]
    string_data = bytearray()
    offsets = []
    for value in strings:
        encoded = value.encode("utf-8")
        offsets.append(len(string_data))
        string_data.extend(_length8(len(value)) + _length8(len(encoded)) + encoded + b"\0")
    strings_start = 28 + len(offsets) * 4
    pool_size = strings_start + len(string_data)
    pool = (
        struct.pack("<HHI", 1, 28, pool_size)
        + struct.pack("<IIIII", len(strings), 0, apk_size.UTF8_FLAG, strings_start, 0)
        + struct.pack("<" + "I" * len(offsets), *offsets)
        + string_data
    )
    value_index = 4 if extract_native_libs else 3
    start_size = 16 + 20 + 20
    start = (
        struct.pack("<HHI", 0x0102, 16, start_size)
        + struct.pack("<II", 1, apk_size.NO_INDEX)
        + struct.pack("<IIHHHHHH", apk_size.NO_INDEX, 1, 20, 20, 1, 0, 0, 0)
        + struct.pack("<IIIHBBI", 5, 2, value_index, 8, 0, 0x12, int(extract_native_libs))
    )
    end = (
        struct.pack("<HHI", 0x0103, 16, 24)
        + struct.pack("<II", 1, apk_size.NO_INDEX)
        + struct.pack("<II", apk_size.NO_INDEX, 1)
    )
    total = 8 + len(pool) + len(start) + len(end)
    return struct.pack("<HHI", 0x0003, 8, total) + pool + start + end


def aligned_extra(filename, alignment=16384, current_offset=0):
    base = current_offset + 30 + len(filename.encode("utf-8"))
    padding = (-base) % alignment
    if padding == 0:
        return b""
    if padding < 4:
        padding += alignment
    return struct.pack("<HH", 0xFFFF, padding - 4) + bytes(padding - 4)


class APKSizeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.apk = Path(self.temp.name) / "sample.apk"

    def write_apk(self, *, manifest="false", library_method=zipfile.ZIP_STORED, alignment=16384, bits=64):
        elf = make_elf(bits=bits, load_alignment=alignment)
        library_name = "lib/arm64-v8a/libsample.so" if bits == 64 else "lib/armeabi-v7a/libsample.so"
        with zipfile.ZipFile(self.apk, "w") as archive:
            native = zipfile.ZipInfo(library_name)
            native.compress_type = library_method
            if library_method == zipfile.ZIP_STORED:
                native.extra = aligned_extra(library_name, alignment)
            archive.writestr(native, elf)
            archive.writestr("assets/flutter_assets/icudtl.dat", b"ICU-data-" * 64, compress_type=zipfile.ZIP_DEFLATED)
            archive.writestr("classes.dex", b"dex\n035\0" + b"D" * 40, compress_type=zipfile.ZIP_DEFLATED)
            archive.writestr("resources.arsc", b"resource-table", compress_type=zipfile.ZIP_DEFLATED)
            if manifest == "missing":
                return elf
            if manifest in ("true", "false"):
                archive.writestr("AndroidManifest.xml", make_binary_manifest(manifest == "true"),
                                 compress_type=zipfile.ZIP_DEFLATED)
            elif manifest == "unset":
                archive.writestr(
                    "AndroidManifest.xml",
                    b'<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application/></manifest>',
                    compress_type=zipfile.ZIP_DEFLATED,
                )
        return elf

    def test_sizes_overhead_icu_elf_sections_and_direct_loading(self):
        elf = self.write_apk()
        report = apk_size.analyze_apk(self.apk)
        library = report["libraries"][0]

        self.assertEqual(report["apk_size"], self.apk.stat().st_size)
        self.assertEqual(report["zip_overhead"], report["apk_size"] - report["compressed_payload"])
        self.assertEqual(report["manifest_flag"], False)
        self.assertEqual(library["mode"], "direct")
        self.assertEqual(library["uncompressed"], len(elf))
        self.assertEqual(library["compressed"], len(elf))
        self.assertEqual(library["native_install_bytes"], 0)
        self.assertEqual(library["data_offset"] % 16384, 0)
        self.assertEqual(report["native_install_extra"], 0)
        self.assertEqual(report["parts"]["Native libraries"]["compressed"], len(elf))
        self.assertLess(report["parts"]["ICU data"]["compressed"], report["parts"]["ICU data"]["uncompressed"])
        self.assertEqual(report["icu_entries"][0]["name"], "assets/flutter_assets/icudtl.dat")
        sections = library["elf"]["sections"]
        self.assertEqual(sections[".text"]["file_bytes"], 4)
        self.assertEqual(sections[".rodata"]["file_bytes"], 5)
        self.assertEqual(sections[".data"]["file_bytes"], 2)
        self.assertEqual(sections[".bss"]["memory_bytes"], 6)
        output, passed = apk_size.format_report(report)
        self.assertTrue(passed)
        self.assertIn("ZIP/container overhead:", output)
        self.assertIn("PT_LOAD max p_align=16384", output)
        self.assertIn("icudtl.dat", output)
        self.assertIn("extra installed bytes", output)

    def test_manifest_requests_extraction_of_compressed_library(self):
        elf = self.write_apk(manifest="true", library_method=zipfile.ZIP_DEFLATED)
        report = apk_size.analyze_apk(self.apk)
        self.assertTrue(report["manifest_flag"])
        self.assertEqual(report["libraries"][0]["mode"], "extracted")
        self.assertEqual(report["native_install_extra"], report["libraries"][0]["uncompressed"])
        self.assertEqual(report["libraries"][0]["native_install_bytes"], len(elf))
        self.assertLess(report["libraries"][0]["compressed"], report["libraries"][0]["uncompressed"])

    def test_icu_native_library_is_identified(self):
        self.write_apk()
        with zipfile.ZipFile(self.apk, "a") as archive:
            archive.writestr("lib/arm64-v8a/libicuuc.so", make_elf(), compress_type=zipfile.ZIP_DEFLATED)

        report = apk_size.analyze_apk(self.apk)
        self.assertEqual(report["icu_libraries"][0]["name"], "lib/arm64-v8a/libicuuc.so")
        output, _ = apk_size.format_report(report)
        self.assertIn("ICU-related native libraries", output)

    def test_unspecified_manifest_default_is_reported_without_guessing(self):
        self.write_apk(manifest="unset")
        report = apk_size.analyze_apk(self.apk)
        self.assertIsNone(report["manifest_flag"])
        self.assertEqual(report["libraries"][0]["mode"], "unknown")
        self.assertIsNone(report["native_install_extra"])
        self.assertIn("default depends on minSdkVersion and AGP", report["libraries"][0]["mode_detail"])

    def test_elf32_and_malformed_native_library(self):
        elf32 = make_elf(bits=32, load_alignment=4096)
        info = apk_size.elf_info(elf32)
        self.assertEqual(info["bits"], 32)
        self.assertEqual(info["sections"][".text"]["file_bytes"], 4)
        self.assertEqual(info["load_alignments"], [4096])
        self.write_apk()
        with zipfile.ZipFile(self.apk, "a") as archive:
            archive.writestr("lib/x86/libbroken.so", b"not an ELF")
        with self.assertRaisesRegex(apk_size.APKSizeError, "not an ELF"):
            apk_size.analyze_apk(self.apk)

    def test_embedded_data_and_selected_abi(self):
        self.write_apk()
        with zipfile.ZipFile(self.apk, "a") as archive:
            archive.writestr("lib/x86/libextra.so", make_elf(), compress_type=zipfile.ZIP_DEFLATED)
        report = apk_size.analyze_apk(self.apk, b"RODAT")
        self.assertEqual(report["native_install_extra"], 0)
        self.assertEqual(report["icu_libraries"][-1]["uncompressed"], 5)

    def test_binary_manifest_flag_and_missing_attribute(self):
        value, source = apk_size.manifest_extract_native_libs(make_binary_manifest(True))
        self.assertIs(value, True)
        self.assertEqual(source, "binary manifest")
        value, source = apk_size.manifest_extract_native_libs(
            b'<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application/></manifest>'
        )
        self.assertIsNone(value)
        self.assertIn("does not set", source)

    def test_cli_baseline_uses_strict_five_percent_limit(self):
        self.write_apk()
        actual = self.apk.stat().st_size
        report = apk_size.analyze_apk(self.apk)
        passing_baseline = actual
        passing = subprocess.run(
            [sys.executable, str(SCRIPT), str(self.apk), "--baseline-bytes", str(passing_baseline)],
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(passing.returncode, 0, passing.stderr)
        self.assertIn("Growth check: PASS", passing.stdout)

        failing_baseline = max(1, actual // 2)
        failing = subprocess.run(
            [sys.executable, str(SCRIPT), str(self.apk), "--baseline-bytes", str(failing_baseline)],
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(failing.returncode, 1, failing.stdout + failing.stderr)
        self.assertIn("Growth check: FAIL", failing.stdout)

        exact, passed = apk_size.format_report(dict(report, apk_size=105), 100)
        self.assertTrue(passed)
        self.assertIn("5.00%", exact)
        _, passed = apk_size.format_report(dict(report, apk_size=106), 100)
        self.assertFalse(passed)


if __name__ == "__main__":
    unittest.main()
