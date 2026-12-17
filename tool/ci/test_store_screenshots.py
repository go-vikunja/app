"""Runs tool/store_screenshots.sh against a fake adb and a fake ImageMagick,
in a copy of the script beside an empty fastlane folder: the app restarted
for the 24-hour clock, the dark theme for the motif dark, a screen saved
twice refused, also once the clock moved on, and the device put back
(docs/store-listing.md). The fake screen's first line is its status bar."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SHOTS = 'fastlane/metadata/android/en-US/images/phoneScreenshots'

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
    f.write(json.dumps(argv[2:]) + '\n')
if argv[:2] != ['-s', 'emulator-5554']:
    sys.exit(1)
command = argv[2:]
if command == ['get-state']:
    print('device')
elif command[:2] == ['shell', 'getprop']:
    print('1\r')
elif command == ['shell', 'settings', 'get', 'system', 'time_12_24']:
    print(read('time_12_24', 'null') + '\r')
elif command == ['shell', 'settings', 'put', 'system', 'time_12_24', '24']:
    write('time_12_24', '24')
elif command == ['shell', 'settings', 'get', 'global', 'sysui_demo_allowed']:
    print('null\r')
elif command == ['shell', 'cmd', 'uimode', 'night']:
    print('Night mode: ' + read('night', 'auto') + '\r')
elif command[:4] == ['shell', 'cmd', 'uimode', 'night']:
    write('night', command[4])
elif command == ['shell', 'wm', 'size']:
    print('Physical size: 1080x2424\r')
elif command == ['shell', 'wm', 'density']:
    print('Physical density: 420\r')
elif command == ['shell', 'pm', 'path', 'io.vikunja.app']:
    print('package:/data/app/io.vikunja.app/base.apk\r')
elif command == ['shell', 'date', '+%H%M']:
    print(read('time', '1700') + '\r')
elif command[:9] == ['shell', 'am', 'broadcast', '-a', 'com.android.systemui.demo', '-e', 'command', 'clock', '-e']:
    write('clock', command[10])
elif command == ['exec-out', 'screencap', '-p']:
    screen = read('screen', 'the Overview')
    if read('count', None) is not None:
        count = str(int(read('count', '0')) + 1)
        write('count', count)
        screen += ' ' + count
    sys.stdout.write(read('clock', '') + '\n' + screen + ' in ' + read('night', 'auto'))
elif command[:3] in (['shell', 'settings', 'put'], ['shell', 'settings', 'delete'], ['shell', 'wm', 'size'],
                     ['shell', 'wm', 'density'], ['shell', 'am', 'broadcast'], ['shell', 'am', 'force-stop'],
                     ['shell', 'monkey', '-p']):
    pass
else:
    print(f'fake adb: unexpected {argv}', file=sys.stderr)
    sys.exit(1)
'''

# identify prints the size, info: the size and a hash of all but the first
# line; any other call copies its first file to its last.
FAKE_MAGICK = r'''
import hashlib
import shutil
import sys

if sys.argv[1] == 'identify':
    print('1080x1920', end='')
elif sys.argv[-1] == 'info:':
    with open(sys.argv[1], 'rb') as f:
        below = f.read().split(b'\n', 1)[1]
    print('1080x1920 ' + hashlib.sha256(below).hexdigest(), end='')
else:
    shutil.copyfile(sys.argv[1], sys.argv[-1])
'''


class StoreScreenshotsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.repo = os.path.join(self.tmp, 'repo')
        self.state = os.path.join(self.tmp, 'state')
        bin_dir = os.path.join(self.tmp, 'bin')
        for directory in (os.path.join(self.repo, 'tool'), self.state, bin_dir):
            os.makedirs(directory)
        shutil.copy2(os.path.join(ROOT, 'tool/store_screenshots.sh'), os.path.join(self.repo, 'tool'))
        for name, source in (('adb', FAKE_ADB), ('magick', FAKE_MAGICK)):
            fake = os.path.join(self.tmp, f'fake_{name}.py')
            with open(fake, 'w', encoding='utf-8') as f:
                f.write(source)
            path = os.path.join(bin_dir, name)
            with open(path, 'w', encoding='utf-8') as f:
                f.write(f'#!/bin/sh\nexec "{sys.executable}" -I "{fake}" "$@"\n')
            os.chmod(path, 0o755)
        self.env = {'PATH': bin_dir + os.pathsep + os.environ.get('PATH', os.defpath), 'HOME': self.tmp,
                    'TMPDIR': self.tmp, 'FAKE_STATE': self.state}

    def device(self, **values):
        for name, value in values.items():
            with open(os.path.join(self.state, name), 'w', encoding='utf-8') as f:
                f.write(value)

    def run_script(self, *argv, answers=''):
        return subprocess.run(['bash', os.path.join(self.repo, 'tool/store_screenshots.sh'), *argv],
                              input=answers, capture_output=True, text=True, timeout=120, env=self.env)

    def calls(self):
        with open(os.path.join(self.state, 'calls.jsonl'), encoding='utf-8') as f:
            return [json.loads(line) for line in f]

    def shot(self, name):
        with open(os.path.join(self.repo, SHOTS, name), encoding='utf-8') as f:
            return f.read().split('\n', 1)[1]

    def index(self, calls, command):
        return calls.index(['shell', *command.split()])

    def test_the_app_restarts_once_the_clock_shows_24_hours(self):
        self.device(time_12_24='12')
        result = self.run_script('android', 'emulator-5554', 'en-US', 'phone', 'overview', answers='\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.shot('01-overview.png'), 'the Overview in no')
        calls = self.calls()
        clock = self.index(calls, 'settings put system time_12_24 24')
        window = self.index(calls, 'wm size 1080x1920')
        stop = self.index(calls, 'am force-stop io.vikunja.app')
        self.assertLess(clock, stop)
        self.assertLess(window, stop)
        self.assertEqual(calls[stop + 1], ['shell', 'monkey', '-p', 'io.vikunja.app', '-c',
                                           'android.intent.category.LAUNCHER', '1'])
        self.assertLess(stop, calls.index(['exec-out', 'screencap', '-p']))
        self.assertEqual(calls[-4:], [['shell', 'settings', 'put', 'system', 'time_12_24', '12'],
                                      ['shell', 'cmd', 'uimode', 'night', 'auto'],
                                      ['shell', 'wm', 'size', 'reset'], ['shell', 'wm', 'density', 'reset']])

    def test_no_wait_refuses_a_running_app_with_12_hour_times(self):
        result = self.run_script('--no-wait', 'android', 'emulator-5554', 'en-US', 'phone', 'overview')
        self.assertEqual(result.returncode, 2)
        self.assertIn('the 24-hour clock is off', result.stderr)
        self.assertIn('adb -s emulator-5554 shell settings put system time_12_24 24', result.stderr)
        reads = [['get-state'], ['shell', 'getprop', 'ro.kernel.qemu'], ['shell', 'getprop', 'ro.boot.qemu'],
                 ['shell', 'settings', 'get', 'global', 'sysui_demo_allowed'],
                 ['shell', 'settings', 'get', 'system', 'time_12_24'], ['shell', 'cmd', 'uimode', 'night'],
                 ['shell', 'wm', 'size'], ['shell', 'wm', 'density']]
        self.assertEqual([call for call in self.calls() if call not in reads], [])
        self.assertFalse(os.path.exists(os.path.join(self.repo, SHOTS)))

    def test_the_dark_theme_only_for_its_motif_and_no_restart_on_a_24_hour_clock(self):
        self.device(time_12_24='24', night='auto', count='0')
        result = self.run_script('--no-wait', 'android', 'emulator-5554', 'en-US', 'phone', 'upcoming', 'dark',
                                 'widget')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([self.shot(name) for name in ('06-upcoming.png', '07-dark.png', '08-widget.png')],
                         ['the Overview 1 in no', 'the Overview 2 in yes', 'the Overview 3 in no'])
        self.assertEqual(self.calls()[-3], ['shell', 'cmd', 'uimode', 'night', 'auto'])
        self.assertNotIn(['shell', 'am', 'force-stop', 'io.vikunja.app'], self.calls())

    def test_a_screen_saved_as_another_motif_a_minute_before_is_refused(self):
        self.device(time_12_24='24', night='no', screen='the board')
        os.makedirs(os.path.join(self.repo, SHOTS))
        with open(os.path.join(self.repo, SHOTS, '02-project-list.png'), 'w', encoding='utf-8') as f:
            f.write('1659\nthe board in no')
        result = self.run_script('--no-wait', 'android', 'emulator-5554', 'en-US', 'phone', 'kanban')
        self.assertEqual(result.returncode, 1)
        self.assertIn(f'error: the screen is the same as {SHOTS}/02-project-list.png, so it is not saved',
                      result.stderr)
        self.assertEqual(sorted(os.listdir(os.path.join(self.repo, SHOTS))), ['02-project-list.png'])

        result = self.run_script('android', 'emulator-5554', 'en-US', 'phone', 'kanban', answers='\ns\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.count('3/8 kanban: open the project Work (Arbeit) in its Kanban view'), 2)
        self.assertEqual(sorted(os.listdir(os.path.join(self.repo, SHOTS))), ['02-project-list.png'])

    def test_automated_ios_acknowledges_only_a_saved_frame(self):
        udid = '00000000-0000-0000-0000-000000000001'
        bindir = os.path.join(self.tmp, 'bin')
        support = os.path.join(self.state, 'Library/Application Support')
        os.makedirs(support)
        for name, body in [('xcrun', """
case "$2 $3" in
  'list devices') echo 'iPhone (00000000-0000-0000-0000-000000000001) (Booted)' ;;
  'get_app_container '*) echo "$FAKE_STATE" ;;
  'status_bar '*) echo "$*" >>"$FAKE_STATE/status" ;;
  'io '*) echo frame >"$7" ;;
esac
"""), ('store-png', """
cp "$1" "$2"
echo '1320x2868 same'
"""), ('sleep', 'exit 0')]:
            path = os.path.join(bindir, name)
            with open(path, 'w', encoding='utf-8') as f:
                f.write('#!/bin/sh\n' + body)
            os.chmod(path, 0o755)
        self.env.update(STORE_PNG='store-png', STORE_SCREENSHOT_ROOT=self.tmp)
        for motif in ('overview', 'project-list'):
            open(os.path.join(support, f'en-US-{motif}'), 'w').close()
        result = self.run_script('--automated', 'ios', udid, 'en-US', 'phone', 'overview', 'project-list')
        self.assertIn('duplicate screen', result.stderr)
        self.assertEqual(os.listdir(support), ['en-US-project-list'])
        self.assertEqual(os.listdir(os.path.join(self.tmp, 'fastlane/screenshots/en-US')),
                         ['01-overview-1320x2868.png'])
        with open(os.path.join(self.state, 'status'), encoding='utf-8') as f:
            status = f.read()
        self.assertIn('--time 9:41', status)
        self.assertTrue(status.endswith(' clear\n'))

    def test_the_list_names_the_motifs(self):
        result = self.run_script('--list')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('  07-dark: the Overview tab in the dark theme', result.stdout)
        self.assertIn('  08-widget: the home screen with the Tasks (Aufgaben) widget of Upcoming', result.stdout)


if __name__ == '__main__':
    unittest.main()
