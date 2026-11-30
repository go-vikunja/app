"""Tests the release scripts' check of the vikunja.io pages
(check_website_pages in tool/ci/release_lib.sh) and the weekly one
(tool/ci/website_pages.sh) with a fake curl first on PATH, and that their list
is what the app and the store listings link."""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LIB = os.path.join(ROOT, 'tool/ci/release_lib.sh')
WEEKLY = os.path.join(ROOT, 'tool/ci/website_pages.sh')
VIKUNJA_IO = re.compile(r'https://vikunja\.io(?:/[^\s`\'"<>()]*)?')

FAKE_CURL = r'''
import json
import os
import sys

argv = sys.argv[1:]
with open(os.environ['FAKE_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(argv) + '\n')
status = json.loads(os.environ['FAKE_PAGES']).get(argv[-1], '000')
sys.stdout.write(argv[argv.index('--write-out') + 1].replace('%{http_code}', status))
sys.exit(6 if status == '000' else 0)
'''

# The caller's refuse: a dry run's, or a real run's, which exits.
HARNESS = r'''
set -euo pipefail
source "$1"
shift
if [[ "$REAL" == 1 ]]; then
  refuse() {
    echo "error: $1" >&2
    exit 1
  }
else
  refuse() {
    echo "warning (dry run): $1" >&2
    echo "REASON $2"
  }
fi
check_website_pages "$@"
'''


def listed_pages():
    result = subprocess.run(['bash', '-c', 'source "$1"; printf "%s\\n" "${RELEASE_WEBSITE_PAGES[@]}"', 'bash', LIB],
                            capture_output=True, text=True, check=True)
    return result.stdout.splitlines()


def read(path):
    with open(os.path.join(ROOT, path), encoding='utf-8') as f:
        return f.read()


def page_of(url):
    return url.split('#', 1)[0]


class WebsitePagesTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        os.mkdir(os.path.join(self.tmp, 'bin'))
        self.log = os.path.join(self.tmp, 'curl.jsonl')
        fake = os.path.join(self.tmp, 'fake_curl.py')
        with open(fake, 'w', encoding='utf-8') as f:
            f.write(FAKE_CURL)
        curl = os.path.join(self.tmp, 'bin', 'curl')
        with open(curl, 'w', encoding='utf-8') as f:
            f.write(f'#!/bin/sh\nexec "{sys.executable}" -I "{fake}" "$@"\n')
        os.chmod(curl, 0o755)
        self.pages = list(dict.fromkeys(page_of(url) for url in listed_pages()))

    def site(self, **changes):
        """Every listed page answering 200, then the changes: page -> status."""
        site = {page: '200' for page in self.pages}
        site.update(changes)
        return site

    def check(self, site, *arguments, real=False, **extra):
        env = {'PATH': os.path.join(self.tmp, 'bin') + os.pathsep + os.environ.get('PATH', os.defpath),
               'FAKE_LOG': self.log, 'FAKE_PAGES': json.dumps(site), 'REAL': '1' if real else '0', **extra}
        return subprocess.run(['bash', '-c', HARNESS, 'bash', LIB, *arguments], env=env, capture_output=True,
                              text=True, timeout=60)

    def weekly(self, site, **extra):
        env = {'PATH': os.path.join(self.tmp, 'bin') + os.pathsep + os.environ.get('PATH', os.defpath),
               'FAKE_LOG': self.log, 'FAKE_PAGES': json.dumps(site), **extra}
        return subprocess.run([WEEKLY], env=env, capture_output=True, text=True, timeout=60)

    def reasons(self, result):
        return [line[len('REASON '):] for line in result.stdout.splitlines() if line.startswith('REASON ')]

    def curl_calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log, encoding='utf-8') as f:
            return [json.loads(line) for line in f]

    def test_pages_that_open_pass(self):
        result = self.check(self.site())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        self.assertEqual(self.reasons(result), [])
        self.assertEqual([line for line in result.stdout.splitlines() if line.startswith('OK: ')],
                         [f'OK: {page} opens signed out.' for page in self.pages])
        calls = self.curl_calls()
        self.assertEqual([call[-1] for call in calls], self.pages, 'a page is fetched once, without its anchor')
        for call in calls:
            self.assertIn('--location', call)
            self.assertEqual(call[call.index('--proto') + 1], '=https')

    def test_a_missing_page_refuses(self):
        result = self.check(self.site(**{'https://vikunja.io/help/mobile': '404'}))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.reasons(result), ['https://vikunja.io/help/mobile answered 404'])
        self.assertIn('warning (dry run): https://vikunja.io/help/mobile answered 404: the app or a store listing '
                      'links it, so it must open for everyone signed out', result.stderr)

    def test_no_answer_refuses(self):
        site = self.site()
        del site['https://vikunja.io/imprint/']
        result = self.check(site)
        self.assertEqual(self.reasons(result), ['https://vikunja.io/imprint/ answered 000'])

    def test_a_real_run_stops(self):
        result = self.check(self.site(**{'https://vikunja.io/help/mobile': '404'}), real=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn('error: https://vikunja.io/help/mobile answered 404: ', result.stderr)
        self.assertEqual(len(self.curl_calls()), len(self.pages), 'every page is fetched before the refusal')

    def test_true_skips_the_check(self):
        down = self.site(**{page: '503' for page in self.pages})
        result = self.check(down, real=True, VIKUNJA_APP_SKIP_WEBSITE_CHECK='true')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('warning: the website pages are not checked: VIKUNJA_APP_SKIP_WEBSITE_CHECK is true',
                      result.stderr)
        self.assertEqual(self.curl_calls(), [], 'a site that is down is not asked')
        self.assertEqual(self.reasons(result), [])

    def test_the_skip_annotates_the_run_on_github(self):
        result = self.check(self.site(), VIKUNJA_APP_SKIP_WEBSITE_CHECK='true', GITHUB_ACTIONS='true')
        self.assertIn('::warning title=Website pages not checked::This release goes out without the check',
                      result.stdout)

    def test_false_empty_and_unset_run_the_check(self):
        for value in ('false', '', None):
            with self.subTest(value):
                extra = {} if value is None else {'VIKUNJA_APP_SKIP_WEBSITE_CHECK': value}
                result = self.check(self.site(**{'https://vikunja.io/help/mobile': '404'}), real=True, **extra)
                self.assertEqual(result.returncode, 1)
                self.assertIn('error: https://vikunja.io/help/mobile answered 404', result.stderr)
                self.assertNotIn('not checked', result.stderr)

    def test_another_value_is_refused(self):
        for value in ('True', '1', 'yes', 'v1.0.1'):
            with self.subTest(value):
                result = self.check(self.site(), real=True, VIKUNJA_APP_SKIP_WEBSITE_CHECK=value)
                self.assertEqual(result.returncode, 1)
                self.assertIn(f'error: VIKUNJA_APP_SKIP_WEBSITE_CHECK is {value}: it must be true or false',
                              result.stderr)
                self.assertEqual(self.curl_calls(), [])

    def test_without_the_skip_nothing_is_said_about_it(self):
        result = self.check(self.site(), real=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('VIKUNJA_APP_SKIP_WEBSITE_CHECK', result.stdout + result.stderr)

    def test_would_names_the_skip(self):
        result = self.check({}, '--would', VIKUNJA_APP_SKIP_WEBSITE_CHECK='true')
        self.assertEqual(result.stdout.strip(),
                         'Would skip the check of the website pages: VIKUNJA_APP_SKIP_WEBSITE_CHECK is true.')

    def test_would_only_names_the_checks(self):
        result = self.check({}, '--would')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [f'Would check that {page} opens signed out.'
                                                       for page in self.pages])
        self.assertEqual(self.curl_calls(), [])

    def test_the_weekly_check_passes_while_every_page_opens(self):
        result = self.weekly(self.site(), GITHUB_ACTIONS='true')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        self.assertNotIn('::error', result.stdout)
        self.assertEqual([call[-1] for call in self.curl_calls()], self.pages)

    def test_the_weekly_check_fails_naming_each_page(self):
        site = self.site(**{'https://vikunja.io/help/mobile': '404'})
        del site['https://vikunja.io/imprint/']
        result = self.weekly(site, GITHUB_ACTIONS='true')
        self.assertEqual(result.returncode, 1)
        self.assertEqual(len(self.curl_calls()), len(self.pages), 'every page is fetched')
        for page, status in (('https://vikunja.io/help/mobile', '404'), ('https://vikunja.io/imprint/', '000')):
            with self.subTest(page):
                self.assertIn(f'error: {page} answered {status}: the app or a store listing links it', result.stderr)
                self.assertIn(f'::error title=Website page does not open::{page} answered {status}: ', result.stdout)
        self.assertNotIn('https://vikunja.io/privacy/', result.stderr)

    def test_the_weekly_check_annotates_only_on_github(self):
        result = self.weekly(self.site(**{'https://vikunja.io/help/mobile': '404'}))
        self.assertEqual(result.returncode, 1)
        self.assertIn('error: https://vikunja.io/help/mobile answered 404', result.stderr)
        self.assertNotIn('::error', result.stdout)

    def test_the_weekly_check_ignores_the_release_switch(self):
        for value in ('true', 'yes'):
            with self.subTest(value):
                open(self.log, 'w', encoding='utf-8').close()
                result = self.weekly(self.site(**{'https://vikunja.io/privacy/': '503'}),
                                     VIKUNJA_APP_SKIP_WEBSITE_CHECK=value)
                self.assertEqual(result.returncode, 1)
                self.assertIn('error: https://vikunja.io/privacy/ answered 503', result.stderr)
                self.assertNotIn('VIKUNJA_APP_SKIP_WEBSITE_CHECK', result.stdout + result.stderr)
                self.assertEqual(len(self.curl_calls()), len(self.pages))


class WebsitePageListTest(unittest.TestCase):
    def test_the_list_is_what_the_app_and_the_listings_link(self):
        enum = re.search(r'enum WebsitePage \{(.*?);', read('app/lib/app/legal.dart'), re.S)
        self.assertIsNotNone(enum, 'no enum WebsitePage in app/lib/app/legal.dart')
        app = re.findall(r"\b\w+\(\s*'([^']*)',?\s*\)", enum.group(1))
        self.assertEqual(len(app), len(re.findall(r'(?m)^  \w+\(', enum.group(1))), 'a WebsitePage not read')
        listings = set()
        for path in glob.glob(os.path.join(ROOT, 'fastlane/metadata/**/*.txt'), recursive=True):
            with open(path, encoding='utf-8') as f:
                listings.update(url.rstrip('.,;:') for url in VIKUNJA_IO.findall(f.read()))
        self.assertIn('https://vikunja.io/help/mobile', listings)
        deletion = set(re.findall(r'Deletion URL: `([^`]+)`', read('docs/store-listing.md')))
        self.assertEqual(len(deletion), 1, deletion)
        pages = listed_pages()
        self.assertEqual(len(pages), len(set(pages)), 'a page listed twice')
        self.assertEqual(sorted(pages), sorted(set(app) | listings | deletion))

    def test_the_documented_addresses(self):
        listing = read('docs/store-listing.md')
        website = listing[listing.index('### The website'):]
        website = website[:website.index('\n### ')]
        for url in listed_pages():
            with self.subTest(url):
                self.assertIn(f'`{url}`', website)

    def test_the_release_scripts_check_the_pages(self):
        for script in ('release_build.sh', 'ios_release.sh'):
            with self.subTest(script):
                text = read(f'tool/ci/{script}')
                self.assertIn('source "$(dirname "${BASH_SOURCE[0]}")/release_lib.sh"', text)
                self.assertRegex(text, r'(?m)^  check_website_pages --would$')
                self.assertRegex(text, r'(?m)^  check_website_pages$')


if __name__ == '__main__':
    unittest.main()
