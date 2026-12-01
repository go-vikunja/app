"""Checks the tool/ci scripts themselves: that they are executable, the
files they call, the lockfiles osv.sh scans and the scanner it runs, and the
scripts ShellCheck lints."""
import glob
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
        self.assertIn('elif [[ "${CI:-}" == true ]]; then\n  echo "error: shellcheck is not installed, and CI needs it" '
                      '>&2\n  exit 1\n', text)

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


if __name__ == '__main__':
    unittest.main()
