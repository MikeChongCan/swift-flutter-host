"""Kill real writers, then use another process to read or save the package."""
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory


def run(action, target, mode, point="", expected=0):
    result = subprocess.run([sys.argv[1], str(action), target], text=True, capture_output=True,
                            env=dict(os.environ, EXCHANGE=mode, POINT=point), timeout=10)
    assert result.returncode == expected, (action, mode, point, result.returncode, result.stdout, result.stderr)
    return result


def prepare(root, name="package"):
    target = root / name
    (target / "folder").mkdir(parents=True)
    for child in ("a", "folder/b"):
        (target / child).write_bytes(bytes([1]) * 65536)
    return target


def check(mode):
    with TemporaryDirectory() as directory:
        target = prepare(Path(directory))
        operations = run(2, target, mode).stderr.splitlines()
        assert run("read", target, mode).stdout.strip() == "2"
        if mode == "native":
            assert operations.count("exchange") == 1 and "backup" not in operations, operations
            start = commit = operations.index("exchange")
        else:
            assert operations.count("backup") == operations.count("publish") == 1, operations
            start, commit = operations.index("backup"), operations.index("publish")
        assert len([x for x in operations[:start] if x.startswith("file-")]) == 2
        assert any(x.startswith("dir-") for x in operations[commit+1:])
        assert "cleanup" in operations
    for index, point in enumerate(["child", *operations, "return"]):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            target = prepare(root)
            run(2, target, mode, point, -signal.SIGKILL)
            expected = 1 if index <= commit else 2
            action = "read" if index % 2 else "reload"
            assert run(action, target, mode).stdout.strip() == str(expected), (mode, point)
            assert list(root.iterdir()) == [target], (mode, point, list(root.iterdir()))
    print(mode, "recovered after", operations, "plus child and return")
    if mode == "native":
        return
    for point in ("full", "sync-error", "dir-eio", "file-einval", "file-enotsup"):
        with TemporaryDirectory() as directory:
            target = prepare(Path(directory))
            run(2, target, mode, point, 2)
            assert (target / "a").read_bytes() == bytes([1]) * 65536
            assert run("read", target, mode).stdout.strip() == "1"
    with TemporaryDirectory() as directory:
        target = prepare(Path(directory), "n" * 255)
        run(2, target, mode, "backup", -signal.SIGKILL)
        run(3, target, mode)
        assert run("read", target, mode).stdout.strip() == "3"
    with TemporaryDirectory() as directory:
        target = prepare(Path(directory))
        run(2, target, mode, "backup", -signal.SIGKILL)
        target.write_text("other")
        run(3, target, mode, expected=2)
        assert target.read_text() == "other"
        target.unlink()
        assert run("read", target, mode).stdout.strip() == "1"
    contention(mode)
    print(mode, "full disk, failed sync, retry, occupied destination and concurrent writers passed")


def contention(mode):
    with TemporaryDirectory() as directory:
        target = prepare(Path(directory))
        env = dict(os.environ, EXCHANGE=mode)
        with subprocess.Popen([sys.argv[1], "2", target], env=dict(env, POINT="pause"),
                              stderr=subprocess.PIPE, text=True) as writer:
            try:
                while True:
                    line = writer.stderr.readline()
                    assert line, "first writer did not reach backup"
                    if line.strip() == "backup":
                        break
                other = subprocess.Popen([sys.argv[1], "3", target], env=env, stderr=subprocess.DEVNULL)
                try:
                    other.wait(timeout=0.3)
                    raise AssertionError("second writer missed the lock")
                except subprocess.TimeoutExpired:
                    pass
            finally:
                writer.kill()
        assert other.wait(timeout=10) == 0
        assert run("read", target, mode).stdout.strip() == "3"


for point in ("dir-einval", "dir-enotsup"):
    with TemporaryDirectory() as directory:
        target = prepare(Path(directory))
        run(2, target, "missing", point)
        assert run("read", target, "missing").stdout.strip() == "2"
        assert list(Path(directory).iterdir()) == [target]


for fault in ("enolck", "enotsup", "search-only", "both"):
    with TemporaryDirectory() as directory:
        root = Path(directory)
        target = prepare(root)
        plain = root / "plain"
        plain.write_text("contents")
        if fault == "search-only":
            root.chmod(0o300)  # Write and search a known path, but no directory listing.
        else:
            os.environ["LOCK_FAILURE"] = fault
        try:
            run("match", plain, "missing")
            read = run("file", plain, "missing")
            if fault == "both":
                assert "only within this process" in read.stderr
            assert run("read", target, "missing").stdout.strip() == "1"
            run(2, target, "missing")
            assert run("read", target, "missing").stdout.strip() == "2"
            run(3, target, "missing", "backup", -signal.SIGKILL)
            assert run("read", target, "missing").stdout.strip() == "2"
        finally:
            root.chmod(0o700)
            os.environ.pop("LOCK_FAILURE", None)
        assert set(root.iterdir()) == {plain, target}
        print(fault, "file, comparison, package read, save and interrupted replacement passed")

# Without directory locks a second process must not "recover" a live writer.
os.environ["LOCK_FAILURE"] = "enolck"
try:
    contention("missing")
finally:
    del os.environ["LOCK_FAILURE"]


for mode in ("missing", "unsupported", "native"):
    check(mode)

# A user folder with the same spelling must not become an unowned journal.
with TemporaryDirectory() as directory:
    root = Path(directory)
    target = prepare(root)
    collision = root / ".swiftui-packages-v1" / target.name / "new"
    collision.mkdir(parents=True)
    (collision / "user").write_text("keep")
    assert run("read", target, "missing").stdout.strip() == "1"
    run(2, target, "missing", expected=2)
    assert (collision / "user").read_text() == "keep"
