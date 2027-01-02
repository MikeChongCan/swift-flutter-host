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
            subprocess.run(["cl", "/nologo", "/std:c17", "/MD", "/O2", "/I" + str(ROOT / "Sources/CHost/include"),
                            Path(__file__).resolve().with_suffix(".c"), "advapi32.lib", "user32.lib"],
                           cwd=work, check=True)
            for args in ([], ["TZ"], ["TZFILE"], ["incomplete"]):
                if args == ["incomplete"]:
                    (work / "swift-host-tz/metaZones.res").unlink()
                with self.subTest(overrides=args):
                    # Start outside the app directory. Lookup must be relative to the exe.
                    subprocess.run([work / "windows_time_zone_test.exe", version, *args], check=True, timeout=20)


if __name__ == "__main__":
    unittest.main()
