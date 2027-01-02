"""Check that the gate app and the PowerShell runner read and write the same log."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


RUNNER = Path(__file__).resolve().parents[2] / "tools/gate0-run.ps1"


@unittest.skipUnless(sys.platform == "win32", "requires the Windows developer shell")
class WindowsGateRunnerTest(unittest.TestCase):
    def test_relative_log_folder_is_relative_to_caller(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            app = work / "release build"
            app.mkdir()
            (app / "writer.c").write_text(r"""
                #include <stdio.h>
                #include <stdlib.h>
                int main(void) {
                    FILE *file = fopen(getenv("SWIFT_HOST_LOG"), "a");
                    if (!file) return 2;
                    fputs("GATE G0 DONE 1/1\n", file);
                    return fclose(file);
                }
            """)
            subprocess.run(["cl", "/nologo", "writer.c", "/Fegate0.exe"], cwd=app, check=True)
            subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", RUNNER,
                            "-Release", app, "-Logs", "gate logs"], cwd=work, check=True, timeout=20)
            log = work / "gate logs/g0-windows-release.log"
            self.assertEqual(log.read_text().splitlines(), ["GATE G0 DONE 1/1", "GATE G0 info exit code 0x00000000"])


if __name__ == "__main__":
    unittest.main()
