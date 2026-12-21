import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parent))
import store_images
from test_check_store_metadata import png


class StoreImagesGuardTest(unittest.TestCase):
    def test_refusals_explain_the_failure(self):
        env = dict(PATH=os.environ['PATH'], GITHUB_ACTIONS='true', GITHUB_REPOSITORY='go-vikunja/app',
                   GITHUB_REPOSITORY_ID='1468952826', GITHUB_REF='refs/heads/main', GH_TOKEN='test-secret')
        with tempfile.TemporaryDirectory() as root:
            scripts = Path(root) / 'tool/ci'
            scripts.mkdir(parents=True)
            for name in ('store_images.sh', 'lib.sh', 'pins.sh', 'release_lib.sh'):
                shutil.copy(Path(__file__).with_name(name), scripts)

            def check(change, message):
                result = subprocess.run(['bash', 'tool/ci/store_images.sh'], cwd=root, env={**env, **change},
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 1)
                self.assertIn(message, result.stderr)
                self.assertNotIn(env['GH_TOKEN'], result.stdout + result.stderr)

            subprocess.run(['git', 'init', '-q'], cwd=root, check=True)
            check({'GITHUB_ACTIONS': ''}, 'GitHub Actions')
            check({'GITHUB_REPOSITORY': 'someone/app'}, 'Expected repository')
            check({'GITHUB_REPOSITORY_ID': '1'}, 'Expected repository')
            check({'GITHUB_REF': 'refs/heads/feature'}, 'on main')
            check({'GH_TOKEN': ''}, 'GH_TOKEN')
            check({'GIT_DIR': 'missing'}, 'Could not read the Git working tree status')
            check({}, 'working tree must be clean')


FAKE_GH = """
import json, os, sys
with open(os.environ['FAKE_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(sys.argv[1:]) + '\\n')
if sys.argv[1:3] == ['pr', 'list']:
    print(os.environ.get('FAKE_OPEN_PR', ''))
elif sys.argv[1:3] == ['pr', 'create']:
    print('https://github.com/go-vikunja/app/pull/8')
else:
    sys.exit('fake gh: unexpected call')
"""

STUB_STAGE = """
import os
with open('fastlane/screenshots/en-US/01.png', 'w', encoding='utf-8') as f:
    f.write(os.environ['STUB_IMAGE'])
"""

IMAGE = 'fastlane/screenshots/en-US/01.png'
BRANCH = 'store-screenshots'


class StoreImagesPullRequestTest(unittest.TestCase):
    """store_images.sh against a bare origin and a fake gh; the staging and
    its checks are stubs, which StoreImagesTest covers."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.repo, self.origin, self.log = self.tmp / 'repo', self.tmp / 'origin.git', self.tmp / 'gh.jsonl'
        (self.tmp / 'bin').mkdir()
        (self.tmp / 'home').mkdir()
        (self.tmp / 'fake_gh.py').write_text(FAKE_GH, encoding='utf-8')
        gh = self.tmp / 'bin/gh'
        gh.write_text(f'#!/bin/sh\nexec "{sys.executable}" -I "{self.tmp / "fake_gh.py"}" "$@"\n', encoding='utf-8')
        gh.chmod(0o755)
        scripts = self.repo / 'tool/ci'
        scripts.mkdir(parents=True)
        for name in ('store_images.sh', 'lib.sh', 'pins.sh', 'release_lib.sh'):
            shutil.copy(Path(__file__).with_name(name), scripts)
        (scripts / 'store_images.py').write_text(STUB_STAGE, encoding='utf-8')
        (self.repo / 'tool/check_store_metadata.py').write_text('', encoding='utf-8')
        for path, text in ((IMAGE, 'old'), ('fastlane/metadata/android/en-US/title.txt', 'Vikunja')):
            (self.repo / path).parent.mkdir(parents=True, exist_ok=True)
            (self.repo / path).write_text(text, encoding='utf-8')
        env = self.env()
        for argv in (['init', '-q', '-b', 'main'], ['add', '.'], ['commit', '-q', '-m', 'init']):
            subprocess.run(['git', *argv], cwd=self.repo, env=env, check=True, capture_output=True)
        subprocess.run(['git', 'init', '-q', '--bare', '-b', 'main', str(self.origin)], check=True, capture_output=True)
        self.git('remote', 'add', 'origin', str(self.origin))
        self.git('push', '-q', 'origin', 'main')
        self.main = self.git('rev-parse', 'HEAD')

    def env(self, **extra):
        return {'PATH': f"{self.tmp / 'bin'}{os.pathsep}{os.environ['PATH']}", 'HOME': str(self.tmp / 'home'),
                'GIT_CONFIG_NOSYSTEM': '1', 'GIT_AUTHOR_NAME': 'Test', 'GIT_AUTHOR_EMAIL': 'test@example.test',
                'GIT_COMMITTER_NAME': 'Test', 'GIT_COMMITTER_EMAIL': 'test@example.test', **extra}

    def git(self, *argv, cwd=None):
        return subprocess.run(['git', *argv], cwd=cwd or self.repo, env=self.env(), check=True, capture_output=True,
                              text=True).stdout.strip()

    def run_script(self, image, open_pr=''):
        self.git('reset', '-q', '--hard', self.main)
        self.log.unlink(missing_ok=True)
        result = subprocess.run(['bash', 'tool/ci/store_images.sh'], cwd=self.repo, capture_output=True, text=True,
                                env=self.env(GITHUB_ACTIONS='true', GITHUB_REPOSITORY='go-vikunja/app',
                                             GITHUB_REPOSITORY_ID='1468952826', GITHUB_REF='refs/heads/main',
                                             GH_TOKEN='test-secret', STUB_IMAGE=image, FAKE_OPEN_PR=open_pr,
                                             FAKE_LOG=str(self.log)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('test-secret', result.stdout + result.stderr)
        lines = self.log.read_text(encoding='utf-8').splitlines() if self.log.exists() else []
        calls = [json.loads(line) for line in lines]
        return result.stdout, [call[:2] for call in calls], calls

    def branch(self):
        origin = ('--git-dir', str(self.origin))
        head = self.git(*origin, 'rev-parse', '-q', '--verify', f'refs/heads/{BRANCH}', cwd=self.tmp)
        image = self.git(*origin, 'show', f'{head}:{IMAGE}', cwd=self.tmp)
        return head, image, self.git(*origin, 'rev-parse', f'{head}^', cwd=self.tmp)

    def test_the_first_run_pushes_the_branch_and_opens_the_pull_request(self):
        out, kinds, calls = self.run_script('new')
        self.assertEqual(self.branch()[1:], ('new', self.main))
        self.assertEqual(kinds, [['pr', 'list'], ['pr', 'create']])
        self.assertIn(BRANCH, calls[1][calls[1].index('--head') + 1])
        self.assertIn('Pushed the screenshots', out)

    def test_the_same_images_again_push_nothing_and_keep_the_open_pull_request(self):
        self.run_script('new')
        head = self.branch()[0]
        out, kinds, _ = self.run_script('new', open_pr='8')
        self.assertEqual(self.branch()[0], head)
        self.assertEqual(kinds, [['pr', 'list']])
        self.assertIn('not pushed', out)
        self.assertIn('#8 is open', out)

    def test_new_images_replace_the_branch_of_the_open_pull_request(self):
        self.run_script('new')
        out, kinds, _ = self.run_script('newer', open_pr='8')
        self.assertEqual(self.branch()[1:], ('newer', self.main))
        self.assertEqual(kinds, [['pr', 'list']])
        self.assertIn('Pushed the screenshots', out)

    def test_the_same_images_on_a_newer_main_are_pushed_onto_it(self):
        self.run_script('new')
        self.git('reset', '-q', '--hard', self.main)
        (self.repo / 'README.md').write_text('moved on', encoding='utf-8')
        self.git('add', 'README.md')
        self.git('commit', '-q', '-m', 'moved on')
        self.git('push', '-q', 'origin', 'main')
        self.main = self.git('rev-parse', 'HEAD')
        out, kinds, _ = self.run_script('new', open_pr='8')
        self.assertEqual(self.branch()[1:], ('new', self.main))
        self.assertEqual(kinds, [['pr', 'list']])
        self.assertIn('Pushed the screenshots', out)

    def test_a_branch_without_an_open_pull_request_gets_one(self):
        self.run_script('new')
        head = self.branch()[0]
        out, kinds, _ = self.run_script('new')
        self.assertEqual(self.branch()[0], head)
        self.assertEqual(kinds, [['pr', 'list'], ['pr', 'create']])
        self.assertIn('not pushed', out)

    def test_images_that_match_main_open_nothing(self):
        out, kinds, _ = self.run_script('old')
        self.assertIn('already match main', out)
        self.assertEqual(kinds, [])
        self.assertEqual(self.git('--git-dir', str(self.origin), 'branch', '--list', BRANCH, cwd=self.tmp), '')


class StoreImagesTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for platform, count in (('android', 22), ('ios', 36)):
            expected = dict(store_images.expected(platform))
            self.assertEqual(len(expected), count)
            for relative, size in expected.items():
                target = self.root / 'build/screens' / platform / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(png(*size, text=relative.name.encode()))

    def test_only_the_expected_files_are_copied(self):
        android = Path('fastlane/metadata/android/en-US/images/phoneScreenshots')
        widget = self.root / android / '08-widget.png'
        widget.parent.mkdir(parents=True)
        widget.write_bytes(b'original')
        (self.root / 'build/screens/android' / android / widget.name).write_bytes(b'new')
        store_images.stage(self.root)
        self.assertEqual(widget.read_bytes(), b'original')
        self.assertEqual(len(list((self.root / 'fastlane').rglob('*.png'))), 59)

    def test_incomplete_or_wrong_images_fail_before_copy(self):
        path, size = next(store_images.expected('android'))
        source = self.root / 'build/screens/android' / path
        source.unlink()
        for content in (None, png(2, 2), png(*size, colour_type=6), b'not png'):
            with self.subTest(content=content):
                if content:
                    source.write_bytes(content)
                with self.assertRaises(ValueError):
                    store_images.stage(self.root)
                self.assertFalse((self.root / 'fastlane').exists())
