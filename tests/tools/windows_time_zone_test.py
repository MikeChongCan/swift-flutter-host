"""Exercise startup against the installed Swift runtime in a Windows developer shell."""
import ctypes
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(sys.platform == "win32", "requires the Windows SDK and Swift runtime")
class WindowsTimeZoneTest(unittest.TestCase):
    def test_startup_and_time_change_broadcasts(self):
        with tempfile.TemporaryDirectory(prefix="zone test ") as directory:
            work = Path(directory)
            subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                            ROOT / "tools/windows-time-zones.ps1", work], check=True)
            pin = (work / "swift-host-tz/pin.properties").read_text()
            version = dict(line.split("=", 1) for line in pin.splitlines())["version"]
            source = Path(__file__).resolve()
            subprocess.run(["cl", "/nologo", "/std:c17", "/MD", "/O2", "/c", "/Fozone_driver.obj",
                            "/I" + str(ROOT / "Sources/CHost/include"), source.with_suffix(".c")], cwd=work, check=True)
            backend = ROOT / "Sources/FlutterBackend"
            subprocess.run(["swiftc", "-parse-as-library", "-emit-executable", backend / "TimeZoneDefaults.swift",
                            backend / "WindowsFormatterZones.swift", source.with_suffix(".swift"), "zone_driver.obj",
                            "-Xlinker", "user32.lib", "-Xlinker", "advapi32.lib", "-o", "windows_time_zone_test.exe"],
                           cwd=work, check=True)
            # A path that needs a short name on a Western Windows installation.
            nested = work / "時区"
            folder = nested / "swift-host-tz"
            shutil.copytree(work / "swift-host-tz", folder)
            exe = shutil.copy2(work / "windows_time_zone_test.exe", nested)
            short = ctypes.create_unicode_buffer(32768)
            ctypes.windll.kernel32.GetShortPathNameW(str(folder), short, len(short))
            if any(p and p.encode("mbcs", "replace").decode("mbcs") == p for p in (str(folder), short.value)):
                subprocess.run([exe, version], check=True, timeout=20)
            else:
                # Volumes with no 8.3 names may have no usable ANSI spelling.
                result = subprocess.run([exe, version], capture_output=True, timeout=20)
                self.assertIn(b"cannot read the Windows path", result.stderr)
            for args in ([], ["TZ"], ["TZFILE"], ["incomplete"]):
                if args == ["incomplete"]:
                    (work / "swift-host-tz/metaZones.res").unlink()
                with self.subTest(overrides=args):
                    # Start outside the app directory. Lookup must be relative to the exe.
                    subprocess.run([work / "windows_time_zone_test.exe", version, *args], check=True, timeout=20)


if __name__ == "__main__":
    unittest.main()
