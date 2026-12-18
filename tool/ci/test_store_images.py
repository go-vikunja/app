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
