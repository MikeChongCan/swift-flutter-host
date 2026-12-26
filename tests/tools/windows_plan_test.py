import importlib.util, io, os, signal, subprocess, sys, tempfile, threading, time, unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("windows_plan", ROOT / "tools/windows_plan.py")
plan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(plan)


class WindowsPlan(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name)
        self.stdout, self.stderr, self.kills = io.BytesIO(), io.BytesIO(), []
        self.taskkill = mock.patch.object(plan.subprocess, "run", side_effect=self.kill)
        self.taskkill.start()
        self.addCleanup(self.taskkill.stop)

    def kill(self, command, **kwargs):
        self.assertEqual(command[:4], ["taskkill", "/T", "/F", "/PID"])
        self.kills.append(int(command[4]))
        os.kill(int(command[4]), signal.SIGTERM)
        return subprocess.CompletedProcess(command, 0)

    def run_script(self, script, seconds=0.12):
        return plan.run([sys.executable, "-u", "-c", script, str(self.folder)], seconds=seconds,
                        stdout=self.stdout, stderr=self.stderr)

    def test_hung_plan_restarts_once_and_streams_both_outputs(self):
        status = self.run_script('''
import pathlib, sys, time
count = pathlib.Path(sys.argv[1]) / 'count'
if not count.exists():
    count.write_text('first')
    print('Building for production...', flush=True)
    print('[Computing dependencies]', flush=True)
    print('[Constructing description]', flush=True)
    print('[Pre-planning 1 / 1061]', flush=True)
    print('[Planning 693 / 1061]', flush=True)
    time.sleep(5)
else:
    print('[Planning 622 / 1061]', flush=True)
    print('[Starting]', flush=True)
    print('[6 / 370] Compiling', flush=True)
    print('compiler note', file=sys.stderr, flush=True)
''')
        self.assertEqual(status, 0)
        self.assertEqual(len(self.kills), 1)
        self.assertIn('Pre-planning'.encode(), self.stdout.getvalue())
        self.assertIn('Compiling'.encode(), self.stdout.getvalue())
        self.assertIn(b'compiler note', self.stderr.getvalue())

    def test_downloads_before_planning_do_not_disarm_timeout(self):
        # In one piece, in two, and with the downloads on the other output.
        for first, second in (('sys.stdout', ''), ('sys.stdout', 'time.sleep(0.03)'), ('sys.stderr', 'time.sleep(0.03)')):
            with self.subTest(first=first, second=second):
                self.kills.clear()
                status = self.run_script('''
import pathlib, sys, time
print('[1/2189] Fetching swift-asn1', file=%s, flush=not %r)
%s
print('[Computing dependencies]', flush=True)
time.sleep(0.03)
print('warning: unknown argument', file=sys.stderr, flush=True)
print('[Pre-planning 1 / 1121]', flush=True)
time.sleep(5)
''' % (first, not second, second), seconds=0.12)
                self.assertEqual(status, 124)
                self.assertEqual(len(self.kills), 4)

    def test_four_stalls_stop_after_three_restarts(self):
        status = self.run_script('''
import pathlib, sys, time
count = pathlib.Path(sys.argv[1]) / 'count'
count.write_text(str(int(count.read_text()) + 1) if count.exists() else '1')
print('[Computing dependencies]', flush=True)
time.sleep(5)
''', seconds=0.07)
        self.assertEqual(status, 124)
        self.assertEqual((self.folder / 'count').read_text(), '4')
        self.assertEqual(len(self.kills), 4)

    def test_silence_resets_on_each_planning_output(self):
        status = self.run_script('''
import sys, time
for line in ('[Computing dependencies]', '[Provisioning 42 / 42]', '[Pre-planning 1 / 1061]',
             '[Planning 622 / 1061]', '[Planning deferred tasks]'):
    print(line, flush=True)
    time.sleep(0.2)
print('done', file=sys.stderr, flush=True)
''', seconds=0.8)
        self.assertEqual(status, 0)
        self.assertEqual(self.kills, [])
        self.assertIn(b'done', self.stderr.getvalue())

    def test_compilation_and_constructing_disarm_timeout(self):
        for marker in ('[Constructing 1 / 2195]', '[Starting]', '[6 / 370] Compiling'):
            with self.subTest(marker=marker):
                status = self.run_script('''
import sys, time
print('[Planning 1 / 1061]', flush=True)
print(%r, flush=True)
time.sleep(0.2)
print('real failure', file=sys.stderr, flush=True)
sys.exit(7)
''' % marker, seconds=0.06)
                self.assertEqual(status, 7)
                self.assertEqual(self.kills, [])
                self.assertIn(b'real failure', self.stderr.getvalue())

    def test_process_exit_does_not_retry(self):
        status = self.run_script('''
import sys
print('[Planning deferred tasks]', flush=True)
print('actual error', file=sys.stderr, flush=True)
sys.exit(9)
''')
        self.assertEqual(status, 9)
        self.assertEqual(self.kills, [])
        self.assertIn(b'actual error', self.stderr.getvalue())

    def test_reported_error_disarms_timeout(self):
        for stream in ('stdout', 'stderr'):
            with self.subTest(stream=stream):
                status = self.run_script('''
import sys, time
print('[Planning 1 / 2]', flush=True)
print('error: failed to plan', file=sys.%s, flush=True)
time.sleep(0.2)
sys.exit(3)
''' % stream, seconds=0.06)
                self.assertEqual(status, 3)
                self.assertEqual(self.kills, [])

    def test_failed_taskkill_returns_failure_without_retry(self):
        def refuse(command, **kwargs):
            self.kills.append(int(command[4]))
            return subprocess.CompletedProcess(command, 1)
        processes = []
        real_popen = subprocess.Popen
        def start(*args, **kwargs):
            process = real_popen(*args, **kwargs)
            processes.append(process)
            return process
        with mock.patch.object(plan.subprocess, "run", side_effect=refuse), \
             mock.patch.object(plan.subprocess, "Popen", side_effect=start):
            try:
                status = self.run_script('''
import time
print('[Planning 1 / 2]', flush=True)
time.sleep(5)
''', seconds=0.06)
                self.assertEqual(status, 1)
                self.assertEqual(len(self.kills), 1)
            finally:
                for process in processes:
                    process.terminate()
                    process.wait()

    def test_silence_before_planning_is_not_stopped(self):
        status = self.run_script('''
import time
time.sleep(0.2)
print('[Planning 1 / 2]', flush=True)
''', seconds=0.06)
        self.assertEqual(status, 0)
        self.assertEqual(self.kills, [])

    def test_output_is_forwarded_before_process_exits(self):
        status = []
        def run():
            status.append(self.run_script('''
import pathlib, sys, time
print('[Planning 1 / 2]', flush=True)
print('live output', flush=True)
gate = pathlib.Path(sys.argv[1]) / 'gate'
while not gate.exists(): time.sleep(0.01)
''', seconds=3))
        thread = threading.Thread(target=run)
        thread.start()
        try:
            deadline = time.monotonic() + 2
            while b'live output' not in self.stdout.getvalue() and time.monotonic() < deadline: time.sleep(0.01)
            self.assertIn(b'live output', self.stdout.getvalue())
        finally:
            (self.folder / 'gate').touch()
            thread.join(timeout=2)
        self.assertEqual(status, [0])
        self.assertEqual(self.kills, [])


if __name__ == "__main__": unittest.main()
