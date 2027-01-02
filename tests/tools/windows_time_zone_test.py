"""Exercise startup against the installed Swift runtime in a Windows developer shell."""
from pathlib import Path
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
            for args in ([], ["TZ"], ["TZFILE"], ["incomplete"]):
                if args == ["incomplete"]:
                    (work / "swift-host-tz/metaZones.res").unlink()
                with self.subTest(overrides=args):
                    # Start outside the app directory. Lookup must be relative to the exe.
                    subprocess.run([work / "windows_time_zone_test.exe", version, *args], check=True, timeout=20)


if __name__ == "__main__":
    unittest.main()
