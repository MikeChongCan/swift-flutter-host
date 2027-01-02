"""Verify direct Swift calls to a separately compiled MSVC C++ class on Windows."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(sys.platform == "win32", "requires the Windows Swift and C++ developer shell")
class WindowsCxxTest(unittest.TestCase):
    def test_value_semantics_and_member_calls(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "module.modulemap").write_text('module CounterKit { requires cplusplus header "Counter.h" }')
            (work / "Counter.h").write_text("""
                class Counter {
                    int value;
                public:
                    explicit Counter(int initial);
                    void add(int amount);
                    int read() const;
                };
            """)
            (work / "Counter.cpp").write_text("""
                #include "Counter.h"
                Counter::Counter(int initial) : value(initial) {}
                void Counter::add(int amount) { value += amount; }
                int Counter::read() const { return value; }
            """)
            (work / "main.swift").write_text("""
                import CounterKit
                let original = Counter(17)
                var copy = original
                copy.add(-20)
                precondition(copy.read() == -3 && original.read() == 17)
            """)
            subprocess.run(["cl", "/nologo", "/std:c++17", "/MD", "/c", "Counter.cpp"], cwd=work, check=True)
            subprocess.run(["swiftc", "-cxx-interoperability-mode=default", "-Xcc", "-std=c++17",
                            "-I", ".", "main.swift", "Counter.obj", "-o", "interop.exe"], cwd=work, check=True)
            subprocess.run([work / "interop.exe"], cwd=work, check=True, timeout=10)


if __name__ == "__main__":
    unittest.main()
