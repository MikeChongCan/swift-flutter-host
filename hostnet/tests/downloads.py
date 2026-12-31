"""Check the files a foreground session leaves after interrupted downloads."""
from contextlib import contextmanager
import os
from pathlib import Path
import resource
import select
import signal
import subprocess
import sys
import tempfile
import uuid

client = [sys.argv[1], sys.argv[2], 'only=partial']


def limit_writes():
    signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
    resource.setrlimit(resource.RLIMIT_FSIZE, (32768, 32768))


def run(directory, mode):
    subprocess.run([*client, 'partial=' + mode], env=dict(os.environ, TMPDIR=str(directory)),
                   timeout=15, check=True, preexec_fn=limit_writes if mode == 'disk' else None)


def files(directory):
    return [file for file in directory.rglob('*') if file.is_file()]


for scenario in ('not-directory', 'public-directory'):
    with tempfile.TemporaryDirectory() as name:
        root = Path(name)
        folder = root / f'swift-host-downloads-{os.getuid()}'
        if scenario == 'not-directory':
            folder.write_bytes(b'keep')
        else:
            folder.mkdir()
            folder.chmod(0o755)
        run(root, scenario)
        if scenario == 'not-directory':
            assert folder.read_bytes() == b'keep'
        else:
            assert not list(folder.iterdir())


for scenario in ('ordered', 'queued', 'resume', 'cut', 'task', 'session', 'async', 'handler', 'disk'):
    with tempfile.TemporaryDirectory() as name:
        root = Path(name)
        run(root, scenario)
        assert not files(root), (scenario, [(f.name, f.stat().st_size) for f in files(root)])


@contextmanager
def holding(root):
    before = set(files(root))
    writer = subprocess.Popen([*client, 'partial=live'], env=dict(os.environ, TMPDIR=str(root)),
                              stdout=subprocess.PIPE)
    try:
        assert select.select([writer.stdout], [], [], 10)[0]
        assert writer.stdout.readline() == b'holding\n'
        partial, = set(files(root)) - before
        assert partial.read_bytes() == b'Y' * 1048576
        yield partial
    finally:
        writer.kill()
        writer.wait()
    assert writer.returncode == -signal.SIGKILL
    assert partial.is_file()


with tempfile.TemporaryDirectory() as name:
    root = Path(name)
    with holding(root) as live:
        with holding(root) as abandoned:
            assert live.parent == abandoned.parent != root
        unrelated = [root / (str(uuid.uuid4()).upper() + '.tmp'), root / live.name,
                     live.parent / 'notes.partial', live.parent / (str(uuid.uuid4()).upper() + '.partial')]
        for path in unrelated:
            path.write_bytes(b'keep')
        alias = live.parent / ('download-' + str(uuid.uuid4()).upper() + '.partial')
        alias.symlink_to(unrelated[0])
        run(root, 'recover')
        assert not abandoned.exists()
        assert live.read_bytes() == b'Y' * 1048576
    run(root, 'recover')
    assert set(files(root)) == set(unrelated) | {alias}
    assert alias.is_symlink()
    assert all(item.read_bytes() == b'keep' for item in unrelated)
    print("PASS live download, process death, recovery, unrelated files")
