"""Runs tool/e2e/accessibility_scan.sh against a fake adb, in a terminal of
its own where it asks for the screens: the passes at 100 % and the largest
font, the findings, the Kanban board, and the font scale put back, also
after a failure (decision log: Accessibility)."""
import json
import os
import pty
import select
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, 'tool/e2e/accessibility_scan.sh')

FAKE_ADB = r'''
import json
import os
import sys

state = os.environ['FAKE_STATE']
argv = sys.argv[1:]


def read(name, default):
    try:
        with open(os.path.join(state, name), encoding='utf-8') as f:
            return f.read()
    except FileNotFoundError:
        return default


def write(name, value):
    with open(os.path.join(state, name), 'w', encoding='utf-8') as f:
        f.write(value)


with open(os.path.join(state, 'calls.jsonl'), 'a', encoding='utf-8') as f:
    f.write(json.dumps(argv) + '\n')
transport = read('transport', '7')
if argv == ['devices', '-l']:
    print('List of devices attached')
    print(f'emulator-5554          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 transport_id:{transport}')
    sys.exit(0)
if argv == ['-s', 'emulator-5554', 'emu', 'avd', 'name']:
    print(read('avd', 'Vikunja_Screens') + '\r\nOK\r')
    sys.exit(0)
if argv[:2] != ['-t', transport]:
    print(f'adb: no device with transport id {argv[1]}', file=sys.stderr)
    sys.exit(1)
command = argv[2:]
if command == ['shell', 'getprop', 'ro.build.version.sdk']:
    print(os.environ['FAKE_API'])
elif command == ['shell', 'dumpsys', 'package', 'io.vikunja.app']:
    print('    versionCode=1000001 minSdk=26 targetSdk=36')
    print(os.environ.get('FAKE_FLAGS', '    pkgFlags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ]'))
elif command == ['shell', 'wm', 'density']:
    print(os.environ.get('FAKE_DENSITY', 'Physical density: 420'))
elif command == ['shell', 'settings', 'get', 'system', 'font_scale']:
    print(read('font_scale', 'null'))
elif command[:5] == ['shell', 'settings', 'put', 'system', 'font_scale'] and len(command) == 6:
    write('font_scale', command[5])
    if os.environ.get('FAKE_SWAP_AFTER') == command[5]:
        write('transport', '8')
        write('avd', os.environ.get('FAKE_SWAP_AVD', read('avd', 'Vikunja_Screens')))
elif command == ['shell', 'settings', 'delete', 'system', 'font_scale']:
    write('font_scale', 'null')
elif command[:2] in (['shell', 'rm'], ['shell', 'uiautomator']):
    pass
elif command[:2] == ['exec-out', 'cat']:
    sys.stdout.write(read('dump', ''))
elif command == ['exec-out', 'screencap', '-p']:
    sys.stdout.write('PNG')
else:
    print(f'fake adb: unexpected {argv}', file=sys.stderr)
    sys.exit(1)
'''

PACKAGE = 'io.vikunja.app'


def node(bounds, desc, clickable=True):
    return (f'<node class="android.view.View" package="{PACKAGE}" clickable="{str(clickable).lower()}" '
            f'content-desc="{desc}" bounds="{bounds}"/>')


def dump(*nodes):
    return ('<?xml version="1.0" encoding="UTF-8"?><hierarchy rotation="0">'
            f'<node class="android.widget.FrameLayout" package="{PACKAGE}" bounds="[0,0][1080,2400]">'
            + ''.join(nodes) + '</node></hierarchy>')


CLEAN = dump(node('[0,200][1080,326]', 'Overview'))
BOARD = dump(node('[0,200][1080,326]', 'To do&#10;2 tasks', clickable=False),
             node('[40,400][145,505]', 'Submit travel expenses'), node('[0,600][1080,726]', ''))
DONE_COLUMN = dump(node('[0,200][1080,326]', 'Done&#10;1 task&#10;Moving a task here marks it as done.',
                        clickable=False))


class AccessibilityScanTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.state = os.path.join(self.tmp, 'state')
        self.out = os.path.join(self.tmp, 'out')
        os.mkdir(self.state)
        bin_dir = os.path.join(self.tmp, 'bin')
        os.mkdir(bin_dir)
        fake = os.path.join(self.tmp, 'fake_adb.py')
        with open(fake, 'w', encoding='utf-8') as f:
            f.write(FAKE_ADB)
        adb = os.path.join(bin_dir, 'adb')
        with open(adb, 'w', encoding='utf-8') as f:
            f.write(f'#!/bin/sh\nexec "{sys.executable}" -I "{fake}" "$@"\n')
        os.chmod(adb, os.stat(adb).st_mode | stat.S_IXUSR)
        self.env = {name: value for name, value in os.environ.items() if name != 'ANDROID_SERIAL'}
        self.env.update({'PATH': bin_dir + os.pathsep + os.environ.get('PATH', os.defpath),
                         'FAKE_STATE': self.state, 'FAKE_API': '36'})
        self.set_state(font_scale='1.15', dump=CLEAN)

    def set_state(self, **values):
        for name, value in values.items():
            with open(os.path.join(self.state, name), 'w', encoding='utf-8') as f:
                f.write(value)

    def state_of(self, name):
        with open(os.path.join(self.state, name), encoding='utf-8') as f:
            return f.read()

    def font_calls(self):
        with open(os.path.join(self.state, 'calls.jsonl'), encoding='utf-8') as f:
            calls = [json.loads(line) for line in f]
        return [' '.join(call[3:]) for call in calls if call[3:5] in (['settings', 'put'], ['settings', 'delete'])]

    def scan(self, *arguments, answers=(), env=None):
        """Runs the scan in a terminal, answering each prompt with the next
        answer; returns its exit code and output."""
        pid, fd = pty.fork()
        if pid == 0:
            try:
                # Run from a background job, the test inherits an ignored
                # SIGINT, and a shell cannot trap a signal ignored at its start.
                signal.signal(signal.SIGINT, signal.SIG_DFL)
                os.execve('/bin/bash', ['bash', SCRIPT, *arguments, 'emulator-5554', self.out],
                          {**self.env, **(env or {})})
            finally:
                os._exit(127)
        answers, output, asked = list(answers), b'', 0
        deadline = time.monotonic() + 120
        while True:
            ready, _, _ = select.select([fd], [], [], max(0.0, deadline - time.monotonic()))
            if not ready:
                os.kill(pid, 9)
                self.fail(f'the scan hangs: {output.decode(errors="replace")}')
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            output += chunk
            while output.count(b'press Enter') > asked:
                asked += 1
                answer = answers.pop(0) if answers else 'q'
                if answer is signal.SIGINT:
                    # Typed, ^C and the line after it race the terminal's
                    # signal; Ctrl-C reaches the scan as this signal.
                    os.killpg(pid, signal.SIGINT)
                else:
                    os.write(fd, answer.encode() + b'\n')
        _, status = os.waitpid(pid, 0)
        os.close(fd)
        return os.waitstatus_to_exitcode(status), output.decode(errors='replace').replace('\r\n', '\n')

    def test_each_screen_runs_at_100_percent_and_at_the_largest_font_then_the_font_scale_goes_back(self):
        code, output = self.scan('--screen', 'overview', answers=['', ''])
        self.assertEqual(code, 0, output)
        self.assertIn('PASS  the installed build (version code 1000001) is a release build', output)
        self.assertIn('PASS  100-overview: every target has a name, 48 × 48 dp and a place of its own', output)
        self.assertIn('PASS  200-overview: every target has a name, 48 × 48 dp and a place of its own', output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 1.0',
                                             'settings put system font_scale 2.0',
                                             'settings put system font_scale 1.15'])
        self.assertEqual(self.state_of('font_scale'), '1.15')
        for name in ('100-overview', '200-overview'):
            for extension in ('xml', 'png', 'txt'):
                self.assertTrue(os.path.isfile(os.path.join(self.out, f'{name}.{extension}')), (name, extension))

    def test_below_android_14_the_largest_font_is_130_percent(self):
        code, output = self.scan('--font', 'largest', '--screen', 'overview', answers=[''], env={'FAKE_API': '33'})
        self.assertEqual(code, 0, output)
        self.assertIn('PASS  130-overview', output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 1.3',
                                             'settings put system font_scale 1.15'])

    def test_the_kanban_board_is_scanned_and_must_be_the_demo_board(self):
        self.set_state(dump=BOARD)
        code, output = self.scan('--font', 'largest', '--screen', 'kanban', answers=[''])
        self.assertEqual(code, 1, output)
        self.assertIn('FAIL  200-kanban: 2 findings (see 200-kanban.txt and 200-kanban.png)', output)
        self.assertIn('      a target of 40 × 40 dp: "Submit travel expenses" at [40,400][145,505]', output)
        self.assertIn('      a target without a name: android.view.View at [0,600][1080,726]', output)
        self.assertIn('PASS  200-kanban: the first column of the demo board', output)
        self.assertEqual(self.state_of('font_scale'), '1.15')

    def test_a_board_that_is_not_downloaded_fails(self):
        code, output = self.scan('--font', 'default', '--screen', 'kanban', '--screen', 'kanban-done',
                                 answers=['', ''])
        self.assertEqual(code, 1, output)
        self.assertIn('FAIL  100-kanban: the first column of the demo board', output)
        self.assertIn('FAIL  100-kanban-done: the done column', output)

    def test_the_done_column_is_found_by_its_hint(self):
        self.set_state(dump=DONE_COLUMN)
        code, output = self.scan('--font', 'default', '--screen', 'kanban-done', answers=[''])
        self.assertEqual(code, 0, output)
        self.assertIn('PASS  100-kanban-done: the done column', output)

    def test_skipping_and_stopping(self):
        code, output = self.scan('--screen', 'overview', '--screen', 'upcoming', answers=['s', 'q'])
        self.assertEqual(code, 0, output)
        self.assertIn('SKIP  100-overview', output)
        self.assertNotIn('200-', output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 1.0',
                                             'settings put system font_scale 1.15'])

    def test_ctrl_c_puts_the_font_scale_back(self):
        code, output = self.scan('--font', 'largest', '--screen', 'overview', answers=[signal.SIGINT])
        self.assertEqual(code, 130, output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 2.0',
                                             'settings put system font_scale 1.15'])
        self.assertEqual(self.state_of('font_scale'), '1.15')

    def scan_without_terminal(self, env=None):
        result = subprocess.run(['bash', SCRIPT, '--font', 'largest', 'emulator-5554', self.out],
                                env={**self.env, **(env or {})}, stdin=subprocess.DEVNULL, capture_output=True,
                                text=True, timeout=120, start_new_session=True)
        return result.returncode, result.stdout + result.stderr

    def test_the_font_scale_goes_back_when_the_scan_fails(self):
        code, output = self.scan_without_terminal()
        self.assertEqual(code, 2, output)
        self.assertIn('error: no answer from the terminal', output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 2.0',
                                             'settings put system font_scale 1.15'])
        self.assertIn('Vikunja_Screens: the font scale is back at 1.15', output)

    def test_a_font_scale_never_set_is_deleted_again(self):
        self.set_state(font_scale='null')
        code, output = self.scan_without_terminal()
        self.assertEqual(code, 2, output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 2.0',
                                             'settings delete system font_scale'])
        self.assertEqual(self.state_of('font_scale'), 'null')

    def test_after_adb_restarted_nothing_is_sent_and_the_serial_is_named(self):
        code, output = self.scan_without_terminal(env={'FAKE_SWAP_AFTER': '2.0'})
        self.assertEqual(code, 2, output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 2.0'])
        self.assertIn('warning: the font scale of Vikunja_Screens is still changed; put it back with  '
                      'adb -s emulator-5554 shell settings put system font_scale 1.15', output)

    def test_nothing_goes_to_another_emulator_on_the_serial_nor_is_it_named(self):
        code, output = self.scan_without_terminal(env={'FAKE_SWAP_AFTER': '2.0', 'FAKE_SWAP_AVD': 'Pixel_9'})
        self.assertEqual(code, 2, output)
        self.assertEqual(self.font_calls(), ['settings put system font_scale 2.0'])
        self.assertIn('warning: the font scale of Vikunja_Screens is still changed, and emulator-5554 no longer runs '
                      'it; once Vikunja_Screens runs again, put it back with  '
                      'adb -s <serial of Vikunja_Screens> shell settings put system font_scale 1.15', output)
        self.assertNotIn('adb -s emulator-5554', output)

    def test_a_debuggable_build_fails_the_release_check(self):
        code, output = self.scan('--font', 'default', '--screen', 'overview', answers=[''],
                                 env={'FAKE_FLAGS': '    flags=[ DEBUGGABLE HAS_CODE ALLOW_CLEAR_USER_DATA ]'})
        self.assertEqual(code, 1, output)
        self.assertIn('FAIL  the installed build (version code 1000001) is a release build', output)

    def test_an_override_density_counts_over_the_physical_one(self):
        self.set_state(dump=dump(node('[40,400][130,490]', 'Small')))
        code, output = self.scan('--font', 'default', '--screen', 'overview', answers=[''],
                                 env={'FAKE_DENSITY': 'Physical density: 420\nOverride density: 320'})
        self.assertEqual(code, 1, output)
        self.assertIn('density 320 dpi', output)
        self.assertIn('      a target of 45 × 45 dp: "Small" at [40,400][130,490]', output)

    def test_the_screens_and_the_arguments(self):
        result = subprocess.run(['bash', SCRIPT, '--list'], capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('  kanban: the project Work (Arbeit) in its Kanban view, at its first column\n', result.stdout)
        self.assertIn('  kanban-done: ', result.stdout)
        for arguments in (['--screen', 'nope', 'emulator-5554', self.out], ['--font', 'huge', 'emulator-5554', self.out],
                          ['emulator-5554']):
            with self.subTest(arguments):
                result = subprocess.run(['bash', SCRIPT, *arguments], capture_output=True, text=True, timeout=60)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertFalse(os.path.exists(os.path.join(self.state, 'calls.jsonl')))


if __name__ == '__main__':
    unittest.main()
