import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('changes.sh').resolve()
ALL = {'android', 'ios', 'contract'}


class ChangesTest(unittest.TestCase):
    def select(self, *paths, event='pull_request', diff_status=0):
        with tempfile.TemporaryDirectory() as tmp:
            git = Path(tmp, 'git')
            git.write_text(f'#!/bin/sh\ncat paths\nexit {diff_status}\n')
            git.chmod(0o755)
            Path(tmp, 'paths').write_bytes(b''.join(os.fsencode(p) + b'\0' for p in paths))
            output = Path(tmp, 'output')
            env = dict(os.environ, PATH=tmp + os.pathsep + os.environ['PATH'],
                       GITHUB_OUTPUT=str(output), GITHUB_EVENT_NAME=event)
            subprocess.run([SCRIPT], cwd=tmp, env=env, check=True)
            flags = dict(line.split('=') for line in output.read_text().splitlines())
            self.assertEqual(flags.keys(), ALL)
            return {job for job, flag in flags.items() if flag == 'true'}

    def test_selects_affected_jobs(self):
        for path, checks in [
            ('docs/development.md', set()),
            ('app/lib/features/home/presentation/home.dart', set()),
            ('plugins/widgets/android/src/Widget.kt', {'android'}),
            ('app/ios/Runner/AppDelegate.swift', {'ios'}),
            ('app/assets/new\nasset', {'android', 'ios'}),
            ('app/lib/features/session/application/session_check.dart', {'contract'}),
            ('app/test/contract/example_test.dart', {'contract'}),
            ('app/lib/l10n/arb/app_en.arb', {'contract'}),
            ('app/lib/l10n/arb/app_fr.arb', set()),
            ('LICENSE', {'android', 'ios'}),
            ('packages/vikunja_api/lib/client.dart', {'contract'}),
            ('app/lib/core/sync/engine.dart', ALL),
            ('pubspec.lock', ALL),
            ('tool/ci/lib.sh', ALL),
        ]:
            with self.subTest(path):
                self.assertEqual(self.select(path), checks)
        self.assertEqual(self.select('app/android/old', 'app/ios/new', 'test_servers/image'), ALL)

    def test_full_runs_and_diff_failures(self):
        for event in ('push', 'workflow_dispatch', 'workflow_call'):
            self.assertEqual(self.select(event=event), ALL)
        with self.assertRaises(subprocess.CalledProcessError):
            self.select(diff_status=128)
