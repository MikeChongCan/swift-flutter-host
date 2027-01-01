"""Exercise Android linker settings and the ICU package editor without a Swift SDK."""
import json
from pathlib import Path
import runpy
import struct
import tempfile
import unittest
from unittest.mock import patch
import subprocess
import sys


link = runpy.run_path(str(Path(__file__).resolve().parents[2] / "tools/android-link.py"))
subset = link["subset"]


def package(items):
    header = bytearray(32)
    header[:4] = b"\x20\0\xda\x27"
    header[10] = 2
    header[12:17] = b"CmnD\x01"
    table = bytearray(struct.pack("<I", len(items)) + bytes(8 * len(items)))
    offsets = []
    for name in items:
        offsets.append(len(table))
        table.extend(b"icudt76l/" + name.encode() + b"\0")
    table.extend(b"\xaa" * (-len(table) % 16))
    for i, name in enumerate(items):
        struct.pack_into("<II", table, 4 + i * 8, offsets[i], len(table))
        table.extend(name.encode().ljust(32, b"."))
    return bytes(header + table)


class FoundationTest(unittest.TestCase):
    def test_archive_skips_only_flags_supplied_to_the_consumer(self):
        libraries = runpy.run_path(str(Path(link["__file__"]).with_name("prebuilt")))["system_libraries"]

        def collect(flags):
            settings = [{"tool": "linker", "kind": {"unsafeFlags": {"_0": flags}}},
                        {"tool": "linker", "kind": {"linkedLibrary": {"_0": "curl"}}}]
            package = {"targets": [{"name": "CCurlHost", "settings": settings}]}
            with patch.dict(libraries.__globals__, output=lambda *args, **kwargs: json.dumps(package)):
                return libraries("android-arm64", ["CCurlHost"])

        pairs = ["-Xlinker", "--wrap=CFURLSession_multi_setopt_sf",
                 "-Xlinker", "--wrap=CFURLSessionMultiHandleAssign",
                 "-Xlinker", "--wrap=CFURLSessionMultiHandleDeinit"]
        self.assertEqual(collect(pairs), ["curl"])
        for invalid in [pairs + ["-Xlinker", "--wrap=unknown"], pairs[:-1], pairs[1:], ["-Xcc", *pairs[1:]]]:
            with self.assertRaisesRegex(SystemExit, "linker setting of CCurlHost"):
                collect(invalid)

    def test_changed_curl_helper_stops_the_build(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            library = root / "swift-resources/usr/lib/swift_static-aarch64/android/lib_CFURLSessionInterface.a"
            library.parent.mkdir(parents=True)
            library.write_bytes(b"other SDK")
            result = subprocess.run([sys.executable, link["__file__"], "--foundation", root / "out", root, "aarch64"],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("CFURLSessionCurlHostIsEqual", result.stderr)
            self.assertIn("tests/foundation/check-waiting-request", result.stderr)
            self.assertFalse((root / "out/links.json").exists())


class DataTest(unittest.TestCase):
    def test_region_script_pool_and_shared_data(self):
        keep = ["brkitr/root.res", "coll/zh_Hant.res", "en.res", "en_GB.res",
                "pool.res", "res_index.res", "root.res", "ubidi.icu", "zh.res", "zone/en.res"]
        data = package(sorted(keep + ["de.res", "coll/de.res", "zone/de_AT.res"]))
        self.assertEqual(subset(data, {"zh", "en"}), package(keep))

    def test_bad_input(self):
        with self.assertRaisesRegex(ValueError, "no ICU locale data"):
            subset(package(["fr.res"]), {"en"})
        with self.assertRaises(ValueError):
            subset(b"not an archive", {"en"})
        broken = bytearray(package(["en.res"]))
        struct.pack_into("<I", broken, 40, 99)
        with self.assertRaises(ValueError):
            subset(broken, {"en"})

    def test_cross_language_alias(self):
        data = package(["fr.res", "rbnf/yue.res", "zh.res"])
        missing = subprocess.CompletedProcess([], 2, stderr="item rbnf/zh_Hant_HK.res depends on missing item rbnf/yue.res\n")
        ok = subprocess.CompletedProcess([], 0, stderr="")
        with tempfile.TemporaryDirectory() as folder, patch.object(subprocess, "run", side_effect=[missing, ok]):
            result = link["checked_subset"](data, {"zh"}, Path(folder) / "test.dat")
            self.assertEqual(result, package(["rbnf/yue.res", "zh.res"]))

    def test_impossible_dependency_fails(self):
        missing = subprocess.CompletedProcess([], 2, stderr="depends on missing item gone.res\n")
        with tempfile.TemporaryDirectory() as folder, patch.object(subprocess, "run", return_value=missing):
            with self.assertRaisesRegex(ValueError, "could not verify"):
                link["checked_subset"](package(["en.res"]), {"en"}, Path(folder) / "test.dat")


if __name__ == "__main__":
    unittest.main()
