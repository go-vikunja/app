"""Checks the tool/ci scripts themselves: that they are executable, the
files they call, the lockfiles osv.sh scans and the scanner it runs, the
scripts ShellCheck lints, the parts of test.sh and the gate of a split
required check."""
import glob
import json
import os
import platform
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


class CiScriptsTest(unittest.TestCase):
    SOURCED = {'lib.sh', 'pins.sh', 'release_lib.sh'}

    def test_the_scripts_are_executable(self):
        for script in sorted(os.listdir(os.path.join(ROOT, 'tool/ci'))):
            if script.endswith('.sh') and script not in self.SOURCED:
                with self.subTest(script):
                    self.assertTrue(os.access(os.path.join(ROOT, 'tool/ci', script), os.X_OK), script)

    def test_the_scripts_call_existing_files(self):
        for script in sorted(os.listdir(os.path.join(ROOT, 'tool/ci'))):
            if not script.endswith('.sh'):
                continue
            with open(os.path.join(ROOT, 'tool/ci', script), encoding='utf-8') as f:
                text = f.read()
            for path in set(re.findall(r'(?:tool|test_servers)/[\w./-]+\.(?:sh|py|yaml|source)', text)):
                with self.subTest(f'{script}: {path}'):
                    self.assertTrue(os.path.isfile(os.path.join(ROOT, path)), path)

    def test_the_release_builds_check_the_sentry_dsn_first_and_never_print_it(self):
        for script in ('release_build.sh', 'ios_release.sh'):
            with open(os.path.join(ROOT, 'tool/ci', script), encoding='utf-8') as f:
                text = f.read()
            with self.subTest(script):
                self.assertIn('\ncheck_sentry_dsn\n', text)
                self.assertLess(text.index('\ncheck_sentry_dsn\n'), text.index('flutter build'))
                for line in text.splitlines():
                    if 'VIKUNJA_APP_SENTRY_DSN' in line and not line.lstrip().startswith('#'):
                        self.assertNotRegex(line, r'\b(echo|printf)\b', line)

    def test_the_scan_covers_the_committed_lockfiles(self):
        with open(os.path.join(ROOT, 'tool/ci/osv.sh'), encoding='utf-8') as f:
            text = f.read()
        files = re.findall(r'--(?:lockfile|config)=(\S+)', text)
        self.assertEqual(sorted(files), ['"${tmp}/editor/build/package-lock.json"',
                                         '"${tmp}/editor/tests/package-lock.json"', 'app/android/app/gradle.lockfile',
                                         'osv-scanner.toml', 'osv-scanner.toml', 'pubspec.lock'])
        self.assertIn('python3 -I tool/ci/editor_test_packages.py app/editor/package-lock.json "${tmp}/editor"', text)
        for path in ('app/android/app/gradle.lockfile', 'app/editor/package-lock.json', 'osv-scanner.toml',
                     'pubspec.lock'):
            self.assertTrue(os.path.isfile(os.path.join(ROOT, path)), path)

    def test_shellcheck_lints_every_committed_script_and_is_not_skipped_on_ci(self):
        with open(os.path.join(ROOT, 'tool/ci/checks.sh'), encoding='utf-8') as f:
            text = f.read()
        (line,) = [line.strip() for line in text.splitlines() if line.strip().startswith('shellcheck ')]
        linted = sorted(os.path.relpath(path, ROOT) for pattern in line.split()[2:]
                        for path in glob.glob(os.path.join(ROOT, pattern)))
        committed = subprocess.run(['git', '-C', ROOT, 'ls-files', '*.sh'], check=True, capture_output=True,
                                   text=True).stdout.split()
        self.assertEqual(linted, sorted(committed))
        self.assertIn('elif [[ "${CI:-}" == true ]]; then\n    echo "error: shellcheck is not installed, and CI needs it" '
                      '>&2\n    exit 1\n', text)

    def test_the_api_level_lint_covers_the_app_and_every_in_repo_plugin(self):
        with open(os.path.join(ROOT, 'tool/ci/android.sh'), encoding='utf-8') as f:
            script = f.read().replace('\\\n', ' ')
        (line,) = [line for line in script.splitlines() if 'lintRelease' in line]
        plugins = sorted(os.path.basename(os.path.dirname(os.path.dirname(path)))
                         for path in glob.glob(os.path.join(ROOT, 'plugins/*/android/build.gradle.kts')))
        self.assertEqual(len(plugins), 3)
        self.assertIn('./gradlew -Pvikunja.apiLevelLint=true ', line)
        self.assertEqual(sorted(re.findall(r':([\w-]+):lintRelease', line)), sorted(['app', *plugins]))
        checks = '"NewApi", "InlinedApi", "UnspecifiedRegisterReceiverFlag"'
        for path in ['app/android/app/build.gradle.kts', *(f'plugins/{name}/android/build.gradle.kts'
                                                           for name in plugins)]:
            with self.subTest(path):
                with open(os.path.join(ROOT, path), encoding='utf-8') as f:
                    gradle = f.read()
                self.assertIn('val apiLevelLint = providers.gradleProperty("vikunja.apiLevelLint").orNull == "true"\n',
                              gradle)
                self.assertIn(f'    if (apiLevelLint) {{\n        lint {{\n            checkOnly += setOf({checks})\n'
                              f'            error += setOf({checks})\n            abortOnError = true\n'
                              '            checkDependencies = false\n        }\n    }\n', gradle)


class OsvScannerTest(unittest.TestCase):
    """Runs tool/ci/osv.sh with a fake osv-scanner and a fake curl first on
    PATH: the curl fails, so nothing is downloaded or scanned for real."""

    def setUp(self):
        if f'{platform.system()}/{platform.machine()}' not in ('Linux/x86_64', 'Darwin/arm64'):
            self.skipTest('osv.sh pins no osv-scanner for this host')
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.bin = os.path.join(self.tmp, 'bin')
        os.mkdir(self.bin)
        self.scanned = os.path.join(self.tmp, 'scanned')
        self.fetched = os.path.join(self.tmp, 'fetched')
        self.fake('osv-scanner', f'if [ "$1" = --version ]; then echo "osv-scanner version: 0.0.1"; exit 0; fi\n'
                                 f'echo "$*" >>"{self.scanned}"\n')
        self.fake('curl', f'echo "$*" >>"{self.fetched}"\nexit 22\n')

    def fake(self, name, body):
        path = os.path.join(self.bin, name)
        with open(path, 'w', encoding='utf-8') as f:
            f.write('#!/bin/sh\n' + body)
        os.chmod(path, 0o755)

    def osv(self, **env):
        return subprocess.run(['bash', os.path.join(ROOT, 'tool/ci/osv.sh')], capture_output=True, text=True,
                              timeout=120, env={'PATH': self.bin + os.pathsep + os.environ.get('PATH', os.defpath),
                                                'HOME': self.tmp, 'TMPDIR': self.tmp, **env})

    def lines(self, path):
        if not os.path.exists(path):
            return []
        with open(path, encoding='utf-8') as f:
            return f.read().splitlines()

    def test_a_ci_runner_downloads_the_pinned_release(self):
        with open(os.path.join(ROOT, 'tool/ci/pins.sh'), encoding='utf-8') as f:
            version = re.search(r'^OSV_SCANNER_VERSION=(\S+)$', f.read(), re.M)[1]
        result = self.osv(GITHUB_ACTIONS='true', RUNNER_ENVIRONMENT='github-hosted')
        self.assertEqual(result.returncode, 22, result.stderr)
        self.assertEqual(self.lines(self.scanned), [])
        (call,) = self.lines(self.fetched)
        self.assertIn(f'https://github.com/google/osv-scanner/releases/download/v{version}/osv-scanner_', call)
        self.assertNotIn('osv-scanner 0.0.1 on PATH', result.stderr)

    def test_elsewhere_the_scanner_on_path(self):
        for env in ({}, {'GITHUB_ACTIONS': 'true', 'RUNNER_ENVIRONMENT': 'self-hosted'}):
            with self.subTest(env=env):
                result = self.osv(**env)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('warning: osv-scanner 0.0.1 on PATH', result.stderr)
                self.assertEqual(self.lines(self.fetched), [])
        self.assertEqual(len(self.lines(self.scanned)), 4)


class TestShTest(unittest.TestCase):
    """Runs tool/ci/test.sh with a fake flutter first on PATH, which records
    each `flutter test` call: its folder, its TZ and its arguments."""

    BERLIN = ('app', 'packages/vikunja_logic')
    PACKAGES = ('packages/vikunja_domain', 'packages/vikunja_logic', 'packages/vikunja_api', 'plugins/vikunja_widgets',
                'plugins/vikunja_storage_flush', 'plugins/vikunja_action_hold')

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        bin_dir = os.path.join(self.tmp, 'bin')
        os.mkdir(bin_dir)
        self.calls = os.path.join(self.tmp, 'calls')
        with open(os.path.join(ROOT, 'tool/ci/pins.sh'), encoding='utf-8') as f:
            version = re.search(r'^FLUTTER_VERSION=(\S+)$', f.read(), re.M)[1]
        flutter = os.path.join(bin_dir, 'flutter')
        with open(flutter, 'w', encoding='utf-8') as f:
            f.write('#!/bin/sh\n'
                    f'if [ "$1" = --version ]; then echo \'{{"frameworkVersion": "{version}"}}\'; exit 0; fi\n'
                    'if [ "$1" != test ]; then exit 0; fi\n'
                    'if [ "$2" != --no-pub ]; then exit 2; fi\n'
                    'shift 2\n'
                    f'printf \'%s\\t%s\\t%s\\n\' "$PWD" "$TZ" "$*" >>"{self.calls}"\n'
                    'if [ -n "$FAKE_NATIVE_ASSETS_FAIL_ONCE" ] && [ ! -e "$FAKE_NATIVE_ASSETS_FAIL_ONCE" ]; then\n'
                    '  : >"$FAKE_NATIVE_ASSETS_FAIL_ONCE"\n'
                    '  echo "Building native assets failed. See the logs for more details."\n'
                    '  exit 1\n'
                    'fi\n'
                    'exit "${FAKE_FLUTTER_EXIT:-0}"\n')
        os.chmod(flutter, 0o755)
        self.path = bin_dir + os.pathsep + os.environ.get('PATH', os.defpath)

    def run_test_sh(self, *args, **env):
        if os.path.exists(self.calls):
            os.remove(self.calls)
        return subprocess.run(['bash', os.path.join(ROOT, 'tool/ci/test.sh'), *args], capture_output=True, text=True,
                              timeout=120, env={'PATH': self.path, 'HOME': self.tmp, 'TMPDIR': self.tmp, **env})

    def recorded(self):
        if not os.path.exists(self.calls):
            return []
        with open(self.calls, encoding='utf-8') as f:
            rows = [line.rstrip('\n').split('\t') for line in f]
        root = os.path.realpath(ROOT)
        return [(os.path.relpath(os.path.realpath(folder), root), zone, arguments.split())
                for folder, zone, arguments in rows]

    def app_test_files(self):
        found = set()
        for folder, _, files in os.walk(os.path.join(ROOT, 'app/test')):
            found.update(os.path.relpath(os.path.join(folder, name), os.path.join(ROOT, 'app'))
                         for name in files if name.endswith('_test.dart'))
        return found

    def assert_packages(self, calls):
        self.assertEqual([(folder, zone) for folder, zone, _ in calls],
                         [('app', 'Europe/Berlin'), ('packages/vikunja_domain', 'America/Los_Angeles'),
                          ('packages/vikunja_logic', 'America/Los_Angeles'), ('packages/vikunja_logic', 'Europe/Berlin'),
                          ('packages/vikunja_api', 'America/Los_Angeles'),
                          *((folder, 'America/Los_Angeles') for folder in self.PACKAGES[3:])])
        for folder, zone, arguments in calls:
            with self.subTest(folder=folder, zone=zone):
                self.assertRegex(arguments[0], r'^--concurrency=[1-9][0-9]*$')
                if zone == 'Europe/Berlin':
                    self.assertTrue(arguments[1:])
                    self.assertTrue(all(path.startswith('test/') for path in arguments[1:]), arguments)
                elif folder == 'packages/vikunja_api':
                    self.assertEqual(arguments[1:], ['--exclude-tags', 'contract'])
                else:
                    self.assertEqual(arguments[1:], [])

    def test_without_arguments_everything_in_order(self):
        result = self.run_test_sh()
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.recorded()
        self.assertEqual(calls[0][:2], ('app', 'America/Los_Angeles'))
        self.assertEqual(len(calls[0][2]), 1, 'the whole app, without a list of files')
        self.assert_packages(calls[1:])

    def test_the_packages(self):
        result = self.run_test_sh('packages')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_packages(self.recorded())

    def test_the_app_shards_run_every_file_once(self):
        shards = 4
        seen = []
        for shard in range(1, shards + 1):
            result = self.run_test_sh('app', str(shard), str(shards))
            self.assertEqual(result.returncode, 0, result.stderr)
            ((folder, zone, arguments),) = self.recorded()
            self.assertEqual((folder, zone), ('app', 'America/Los_Angeles'))
            self.assertRegex(arguments[0], r'^--concurrency=[1-9][0-9]*$')
            self.assertLessEqual(abs(len(arguments[1:]) - len(self.app_test_files()) / shards), 1)
            seen += arguments[1:]
        self.assertEqual(len(seen), len(set(seen)))
        self.assertEqual(set(seen), self.app_test_files())

    def test_dedicated_sweep_shards(self):
        sweeps = sorted(path for path in self.app_test_files()
                        if os.path.dirname(path) == 'test/a11y' and path.endswith('_sweep_test.dart'))
        sweeps.append('test/app/accessibility_smoke_test.dart')
        seen = list(sweeps)
        for shard in range(1, 7):
            result = self.run_test_sh('app', str(shard), '6', '2')
            self.assertEqual(result.returncode, 0, result.stderr)
            ((_, _, args),) = self.recorded()
            if shard <= 2:
                self.assertEqual(args[1:3], ['--total-shards=2', f'--shard-index={shard - 1}'])
                self.assertCountEqual(args[3:], sweeps)
            else:
                counts = []
                for path in args[1:]:
                    with open(os.path.join(ROOT, 'app', path), 'rb') as f:
                        counts.append(f.read().count(b'testWidgets('))
                self.assertEqual(counts, sorted(counts, reverse=True))
                seen.extend(args[1:])
        self.assertCountEqual(seen, self.app_test_files())

    def test_libraries_and_plugins_cover_packages(self):
        calls = []
        for part in ('libraries', 'plugins'):
            result = self.run_test_sh('packages', part)
            self.assertEqual(result.returncode, 0, result.stderr)
            calls.extend(self.recorded())
        self.run_test_sh('packages')
        self.assertCountEqual(calls, self.recorded())

    def test_a_failure_fails_the_part(self):
        for args in ((), ('packages',), ('app', '2', '3')):
            with self.subTest(args):
                result = self.run_test_sh(*args, FAKE_FLUTTER_EXIT='1')
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(len(self.recorded()), 1)

    def test_on_ci_native_assets_that_failed_to_build_run_once_more(self):
        marker = os.path.join(self.tmp, 'failed-once')
        result = self.run_test_sh('app', '1', '4', CI='true', FAKE_NATIVE_ASSETS_FAIL_ONCE=marker)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.recorded()), 2)
        os.remove(marker)
        result = self.run_test_sh('app', '1', '4', FAKE_NATIVE_ASSETS_FAIL_ONCE=marker)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(self.recorded()), 1)
        result = self.run_test_sh('app', '1', '4', CI='true', FAKE_FLUTTER_EXIT='1')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(self.recorded()), 1)

    def test_in_parallel_the_same_calls_and_every_part_s_failure(self):
        result = self.run_test_sh('--parallel')
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.recorded()
        app = [call for call in calls if call[0] == 'app']
        self.assertEqual([(folder, zone, len(arguments)) for folder, zone, arguments in app[:1]],
                         [('app', 'America/Los_Angeles', 1)])
        self.assert_packages(app[1:] + [call for call in calls if call[0] != 'app'])
        result = self.run_test_sh('--parallel', FAKE_FLUTTER_EXIT='1')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(sorted(folder for folder, _, _ in self.recorded()), ['app', 'packages/vikunja_domain'])
        self.assertIn('error: the app part failed', result.stderr)
        self.assertIn('error: the packages part failed', result.stderr)

    def test_the_concurrency_can_be_set(self):
        result = self.run_test_sh('packages', VIKUNJA_APP_TEST_CONCURRENCY='11')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual({arguments[0] for _, _, arguments in self.recorded()}, {'--concurrency=11'})
        for value in ('0', 'x', '-1', '2 3'):
            with self.subTest(value):
                result = self.run_test_sh('packages', VIKUNJA_APP_TEST_CONCURRENCY=value)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('VIKUNJA_APP_TEST_CONCURRENCY', result.stderr)
                self.assertEqual(self.recorded(), [])

    def test_wrong_arguments(self):
        for args in (('app',), ('app', '1'), ('app', '0', '4'), ('app', '5', '4'), ('app', '1', 'x'),
                     ('app', '01', '4'), ('app', '1', '4', '5'), ('app', '1', '4', '4'), ('app', '1', '4', '0'),
                     ('packages', 'x'), ('all',), ('--app',),
                     ('--parallel', 'x'), ('parallel',)):
            with self.subTest(args):
                result = self.run_test_sh(*args)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn('usage: tool/ci/test.sh', result.stderr)
                self.assertEqual(self.recorded(), [])


class NeedsSucceededTest(unittest.TestCase):
    def run_gate(self, needs):
        env = {'PATH': os.environ.get('PATH', os.defpath)}
        if needs is not None:
            env['NEEDS'] = needs
        return subprocess.run(['bash', os.path.join(ROOT, 'tool/ci/needs_succeeded.sh')], capture_output=True,
                              text=True, timeout=60, env=env)

    def test_passes_only_when_every_needed_job_succeeded(self):
        ok = {'result': 'success', 'outputs': {}}
        result = self.run_gate(json.dumps({'static-checks': ok, 'app-tests': ok, 'package-tests': ok}))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('app-tests: success', result.stdout)
        for outcome in ('failure', 'cancelled', 'skipped', None):
            with self.subTest(outcome):
                failed = {'result': outcome} if outcome else {}
                result = self.run_gate(json.dumps({'static-checks': ok, 'app-tests': failed}))
                self.assertEqual(result.returncode, 1)
                self.assertIn('error: app-tests did not succeed', result.stderr)

    def test_fails_without_needed_jobs(self):
        for needs in (None, '', '{}'):
            with self.subTest(needs):
                self.assertEqual(self.run_gate(needs).returncode, 1)


if __name__ == '__main__':
    unittest.main()
