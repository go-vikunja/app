"""Tests tool/ci/play_listing.py through its command line, against the fake
token endpoint and Play edits API of test_play_upload.py on 127.0.0.1 with the
listing's calls added, and tool/ci/play_listing.sh around it. The networked
tests need openssl for the per-run test key and are skipped without it."""
import copy
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import urllib.parse

from test_check_store_metadata import Tree, check_store_metadata, jpeg, png
from test_play_upload import (API, EDIT, OPENSSL, REVIEW_AUTOMATIC, REVIEW_REFUSED, UPLOAD, FakePlay, generate_key,
                              write_service_account)

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, 'tool/ci/play_listing.py')
WRAPPER = os.path.join(ROOT, 'tool/ci/play_listing.sh')
SECRET = 'VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON'
OFFICIAL = {'GITHUB_ACTIONS': 'true', 'GITHUB_REPOSITORY': 'go-vikunja/app', 'GITHUB_REPOSITORY_ID': '1468952826',
            'GITHUB_REF': 'refs/heads/main'}
LANGUAGES = tuple(check_store_metadata.LOCALES)
SCREENSHOT_TYPES = tuple(check_store_metadata.PLAY_SCREENSHOTS)
IMAGE_TYPES = SCREENSHOT_TYPES + ('icon', 'featureGraphic')
ICON = 'branding/png/play-icon-512.png'
FEATURE_GRAPHIC = 'branding/png/feature-graphic-1024x500.png'
TEXTS = {'title': 'Vikunja', 'shortDescription': 'Tasks offline, with reminders',
         'fullDescription': 'Vikunja is a task manager. This is its app.'}
COMMIT = f'{API}/edits/{EDIT}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW'
NOT_SENT = '&changesNotSentForReview=true'
VIDEO = 'https://www.youtube.com/watch?v=vikunja-test'
SECTION = 'docs/releasing.md, section The workflow "Store listing"'
LISTING = re.compile(rf'{re.escape(API)}/edits/{EDIT}/listings/([\w-]+)(?:/(\w+))?')
UPLOADS = re.compile(rf'{re.escape(UPLOAD)}/edits/{EDIT}/listings/([\w-]+)/(\w+)\?uploadType=media')
LISTING_KINDS = {'details', 'listing-get', 'listing-update', 'images-list', 'images-deleteall', 'images-upload',
                 'commit'}
UNCHANGED = (['token', 'insert', 'details'] + (['listing-get'] + ['images-list'] * len(IMAGE_TYPES)) * len(LANGUAGES)
             + ['delete'])


def images_of(language):
    return f'fastlane/metadata/android/{language}/images'


def read_bytes(path):
    with open(path, 'rb') as f:
        return f.read()


def local_images(root):
    """Per (language, image type) the files' bytes the listing has, in order."""
    found = {}
    for language in LANGUAGES:
        images = os.path.join(root, images_of(language))
        for image_type in SCREENSHOT_TYPES:
            folder = os.path.join(images, image_type)
            names = sorted(os.listdir(folder)) if os.path.isdir(folder) else []
            found[(language, image_type)] = [read_bytes(os.path.join(folder, name)) for name in names
                                             if not name.startswith('.')]
        for image_type, own, shared in (('icon', 'icon.png', ICON), ('featureGraphic', 'featureGraphic.png',
                                                                      FEATURE_GRAPHIC)):
            path = os.path.join(images, own)
            found[(language, image_type)] = [read_bytes(path if os.path.isfile(path) else os.path.join(root, shared))]
    return found


def first_run(images):
    """The requests of a run that finds no listing on Play."""
    kinds = ['token', 'insert', 'details']
    for language in LANGUAGES:
        kinds += ['listing-get', 'listing-update']
        for image_type in IMAGE_TYPES:
            files = images[(language, image_type)]
            kinds += ['images-list'] + (['images-deleteall'] + ['images-upload'] * len(files) if files else [])
    return kinds + ['commit']


def run_script(arguments, home, extra_env=None):
    env = {'PATH': os.environ.get('PATH', os.defpath), 'HOME': home, 'TMPDIR': home, 'no_proxy': '*'}
    env.update(extra_env or {})
    return subprocess.run([sys.executable, '-I', SCRIPT, *arguments], env=env, capture_output=True, text=True,
                          timeout=120)


class FakeListingPlay(FakePlay):
    """FakePlay with the listing's calls. `listings` (by language) and
    `images` (by language and image type) are what Play has; an edit works on
    a copy that its commit takes over. A language without a listing answers
    404, its images too. `answered_sha256` replaces the sha256 an upload
    answers, as if Play had changed the image; `in_review` is the answer to a
    commit while changes are in review, unless the commit lets it cancel
    them, which sets `cancelled_review`."""

    def __init__(self, public_key=None):
        self.listings = {}
        self.images = {}
        self.details = {'defaultLanguage': 'en-US'}
        self.answered_sha256 = None
        self.in_review = None
        self.cancelled_review = False
        self.edit = ({}, {})
        super().__init__(public_key)

    def _kind(self, method, path):
        listing = LISTING.fullmatch(path)
        if method == 'POST' and urllib.parse.urlsplit(path).path == f'{API}/edits/{EDIT}:commit':
            return 'commit'
        if (method, path) == ('GET', f'{API}/edits/{EDIT}/details'):
            return 'details'
        if listing and listing[2] is None:
            return {'GET': 'listing-get', 'PUT': 'listing-update'}.get(method, 'unknown')
        if listing:
            return {'GET': 'images-list', 'DELETE': 'images-deleteall'}.get(method, 'unknown')
        if method == 'POST' and UPLOADS.fullmatch(path):
            return 'images-upload'
        return super()._kind(method, path)

    def handle(self, method, path, headers, body):
        kind = self._kind(method, path)
        if kind == 'insert':
            self.edit = (copy.deepcopy(self.listings), copy.deepcopy(self.images))
        if kind not in LISTING_KINDS:
            return super().handle(method, path, headers, body)
        match = LISTING.fullmatch(path) or UPLOADS.fullmatch(path)
        language, image_type = (match[1], match[2]) if match else (None, None)
        self.requests.append({'kind': kind, 'method': method, 'path': path, 'content_type': headers.get('Content-Type'),
                              'body': body, 'language': language, 'image_type': image_type})
        if headers.get('Authorization') != f'Bearer {self.token}':
            return 401, {'error': {'code': 401, 'message': 'Request had invalid authentication credentials.'}}
        if kind in self.errors:
            return self.errors[kind]
        if kind == 'details':
            return 200, self.details
        if kind == 'commit':
            return self._commit(path)
        listings, images = self.edit
        if kind == 'listing-update':
            listings[language] = json.loads(body)
            return 200, listings[language]
        if language not in listings:
            return 404, {'error': {'code': 404, 'message': 'Listing not found.'}}
        if kind == 'listing-get':
            return 200, listings[language]
        key = (language, image_type)
        if kind == 'images-list':
            return 200, ({'images': images[key]} if images.get(key) else {})
        if kind == 'images-deleteall':
            deleted = images.pop(key, [])
            return 200, ({'deleted': deleted} if deleted else {})
        image = {'id': str(sum(len(found) for found in images.values()) + 1), 'url': 'https://play-lh.example.test/x',
                 'sha1': hashlib.sha1(body).hexdigest(),
                 'sha256': self.answered_sha256 or hashlib.sha256(body).hexdigest()}
        images.setdefault(key, []).append(image)
        return 200, {'image': image}

    def _commit(self, path):
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(path).query)
        if self.in_review:
            if query.get('changesInReviewBehavior') == ['ERROR_IF_IN_REVIEW']:
                return self.in_review
            self.cancelled_review = True
        if (query.get('changesNotSentForReview') == ['true']) != self.review_refused:
            return REVIEW_REFUSED if self.review_refused else REVIEW_AUTOMATIC
        self.listings, self.images = self.edit
        return 200, {'id': EDIT}

    def hashes(self, language, image_type):
        return [image['sha256'] for image in self.images.get((language, image_type), [])]


class Fixture(unittest.TestCase):
    """A valid listing with every phone and tablet motif in both languages
    and the graphics of branding/png."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.tree = Tree()
        self.addCleanup(self.tree.remove)
        self.root = self.tree.root
        self.tree.screenshots()
        for language in LANGUAGES:
            for number, motif in enumerate(check_store_metadata.PLAY_MOTIFS['tenInchScreenshots'], 1):
                self.tree.write(f'{images_of(language)}/tenInchScreenshots/{number:02d}-{motif}.png',
                                png(2560, 1440, text=motif.encode()))
        self.tree.write(ICON, png(512, 512, colour_type=6))
        self.tree.write(FEATURE_GRAPHIC, png(1024, 500))
        self.missing_account = os.path.join(self.tmp, 'no-such-account.json')

    def path(self, name):
        return os.path.join(self.root, name)

    def arguments(self, api_root='https://androidpublisher.googleapis.com', account=None):
        arguments = ['--root', self.root, '--api-root', api_root]
        if account is not None:
            arguments += ['--service-account-file', account]
        return arguments


class ArgumentTest(Fixture):
    def assert_usage_error(self, arguments, text):
        result = run_script(arguments, self.tmp)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn(text, result.stderr)
        self.assertEqual(result.stdout, '')

    def test_service_account_required_without_dry_run(self):
        self.assert_usage_error(self.arguments(), '--service-account-file is required without --dry-run')

    def test_plain_http_only_to_this_machine(self):
        for root in ('http://androidpublisher.googleapis.com', 'http://127.0.0.1.example.com',
                     'http://localhost@example.com', 'ftp://127.0.0.1', 'https://'):
            with self.subTest(root=root):
                self.assert_usage_error(self.arguments(api_root=root) + ['--dry-run'], '--api-root')

    def test_package_and_root(self):
        self.assert_usage_error(self.arguments() + ['--package', 'io.vikunja.app/../x', '--dry-run'],
                                'not an application id')
        missing = os.path.join(self.tmp, 'no-such-directory')
        self.assert_usage_error(['--root', missing, '--dry-run'], f'--root {missing} is not a directory')
        self.assert_usage_error(self.arguments() + ['--dry-run', '--track', 'beta'], 'unrecognized arguments')


class CheckTest(Fixture):
    """Every check runs before any request, with --dry-run too."""

    def assert_refused(self, *messages):
        fake = FakeListingPlay()
        self.addCleanup(fake.close)
        for flags in (['--dry-run'], []):
            with self.subTest(flags=flags):
                result = run_script(self.arguments(api_root=fake.root, account=self.missing_account) + flags,
                                    self.tmp)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(result.stdout, '')
                lines = result.stderr.splitlines()
                self.assertTrue(all(line.startswith('error: ') for line in lines), lines)
                for message in messages:
                    self.assertEqual(lines.count(f'error: {message}'), 1, lines)
        self.assertEqual(fake.requests, [])

    def assert_accepted(self):
        result = run_script(self.arguments() + ['--dry-run'], self.tmp)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')

    def test_the_fixture_is_accepted(self):
        self.assert_accepted()

    def test_a_store_metadata_error(self):
        self.tree.write('fastlane/metadata/android/en-US/title.txt', 'Tasks\n')
        self.assert_refused('fastlane/metadata/android/en-US/title.txt: must be "Vikunja"')

    def test_an_unknown_language_directory(self):
        self.tree.write('fastlane/metadata/android/fr-FR/title.txt', 'Vikunja\n')
        self.tree.write('fastlane/metadata/android/.DS_Store', '')
        self.assert_refused('fastlane/metadata/android/fr-FR: not a listing language, which are en-US, de-DE')

    def test_a_missing_icon(self):
        os.remove(self.path(ICON))
        self.assert_refused(*(f'{language} has no icon, which Play needs: neither '
                              f'{images_of(language)}/icon.png nor {ICON} exists' for language in LANGUAGES))

    def test_two_to_eight_phone_screenshots(self):
        phones = f'{images_of("en-US")}/phoneScreenshots'
        for name in sorted(os.listdir(self.path(phones)))[1:]:
            os.remove(self.path(f'{phones}/{name}'))
        shutil.rmtree(self.path(f'{images_of("de-DE")}/phoneScreenshots'))
        self.assert_refused(f'{phones}: 1 phone screenshots, Play needs 2 to 8',
                            f'{images_of("de-DE")}/phoneScreenshots: 0 phone screenshots, Play needs 2 to 8')

    def test_a_screenshot_of_more_than_8_mib(self):
        path = f'{images_of("en-US")}/phoneScreenshots/01-overview.png'
        limit = 8 * 1024 * 1024
        padding = limit - len(png(1080, 1920, text=b'x')) + 1
        self.tree.write(path, png(1080, 1920, text=b'x' * padding))
        self.assertEqual(os.path.getsize(self.path(path)), limit)
        self.assert_accepted()
        self.tree.write(path, png(1080, 1920, text=b'x' * (padding + 1)))
        self.assert_refused(f'{path}: {limit + 1} bytes, Play takes {limit} bytes at most for a screenshot')

    def test_only_png_or_jpeg(self):
        path = f'{images_of("de-DE")}/phoneScreenshots/02-project-list.png'
        self.tree.write(path, b'GIF89a' + b'\x00' * 64)
        self.assert_refused(f'{path}: not a PNG or JPEG image')

    def test_the_graphics_play_takes(self):
        icon_rule = 'the icon must be a 512x512 PNG with alpha'
        feature_rule = 'the feature graphic must be a 1024x500 PNG or JPEG without alpha'
        big_icon = png(512, 512, colour_type=6, text=b'x' * (1024 * 1024))
        own_icon = f'{images_of("de-DE")}/icon.png'
        for name, content, message in [
            (ICON, png(512, 512), f'{ICON}: a 512x512 PNG without alpha: {icon_rule}'),
            (ICON, jpeg(512, 512), f'{ICON}: a 512x512 JPEG without alpha: {icon_rule}'),
            (ICON, png(1024, 1024, colour_type=6), f'{ICON}: a 1024x1024 PNG with alpha: {icon_rule}'),
            (ICON, big_icon, f'{ICON}: {len(big_icon)} bytes, Play takes 1048576 bytes at most for the icon'),
            (own_icon, png(512, 512, text=b'de'), f'{own_icon}: a 512x512 PNG without alpha: {icon_rule}'),
            (FEATURE_GRAPHIC, png(1024, 500, colour_type=6),
             f'{FEATURE_GRAPHIC}: a 1024x500 PNG with alpha: {feature_rule}'),
            (FEATURE_GRAPHIC, b'GIF89a', f'{FEATURE_GRAPHIC}: not a PNG or JPEG image'),
        ]:
            with self.subTest(message):
                self.tree.write(name, content)
                self.assert_refused(message)
                if name == own_icon:
                    os.remove(self.path(own_icon))
                self.tree.write(ICON, png(512, 512, colour_type=6))
                self.tree.write(FEATURE_GRAPHIC, png(1024, 500))
        self.tree.write(FEATURE_GRAPHIC, jpeg(1024, 500))
        self.assert_accepted()

    def test_every_error_is_listed(self):
        self.tree.write('fastlane/metadata/android/de-DE/title.txt', 'Tasks\n')
        self.tree.write('fastlane/metadata/android/fr-FR/title.txt', 'Vikunja\n')
        os.remove(self.path(FEATURE_GRAPHIC))
        self.assert_refused('fastlane/metadata/android/de-DE/title.txt: must be "Vikunja"',
                            'fastlane/metadata/android/fr-FR: not a listing language, which are en-US, de-DE',
                            f'de-DE has no featureGraphic, which Play needs: neither '
                            f'{images_of("de-DE")}/featureGraphic.png nor {FEATURE_GRAPHIC} exists')


class DryRunTest(Fixture):
    def test_reads_no_credential_and_sends_nothing(self):
        fake = FakeListingPlay()
        self.addCleanup(fake.close)
        result = run_script(self.arguments(api_root=fake.root, account=self.missing_account) + ['--dry-run'],
                            self.tmp)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        self.assertEqual(fake.requests, [])
        lines = result.stdout.splitlines()
        self.assertTrue(all(line.startswith('Would ') for line in lines), lines)
        self.assertEqual(len(lines), 3 + len(LANGUAGES) * (1 + len(IMAGE_TYPES)) + 1)
        edit = f'{fake.root}{API}/edits/<edit>'
        self.assertIn(f'{fake.root}{API}/edits (edits.insert)', lines[1])
        self.assertIn(f'{edit}/details (edits.details.get)', lines[2])
        self.assertTrue(lines[3].startswith(f'Would GET {edit}/listings/en-US (listings.get)'), lines[3])
        self.assertTrue(lines[3].endswith(f': title 7 characters, shortDescription {len(TEXTS["shortDescription"])} '
                                          f'characters, fullDescription {len(TEXTS["fullDescription"])} characters'))
        folder = f'{images_of("en-US")}/phoneScreenshots'
        files = ', '.join(f'{folder}/{name} ({os.path.getsize(self.path(os.path.join(folder, name)))} bytes)'
                          for name in sorted(os.listdir(self.path(folder))))
        self.assertIn(f'and POST each in turn to {fake.root}{UPLOAD}/edits/<edit>/listings/en-US/phoneScreenshots'
                      f'?uploadType=media (images.upload): {files}', lines[4])
        self.assertIn('unless Play has these 8 in this order', lines[4])
        self.assertEqual(lines[5], f'Would GET {edit}/listings/en-US/sevenInchScreenshots (images.list) and warn if '
                                   'Play has any: the repository has none')
        self.assertIn('unless Play has these 4 in this order', lines[6])
        self.assertTrue(lines[7].endswith(f': {ICON} ({os.path.getsize(self.path(ICON))} bytes)'), lines[7])
        self.assertTrue(lines[8].endswith(f': {FEATURE_GRAPHIC} ({os.path.getsize(self.path(FEATURE_GRAPHIC))} '
                                          'bytes)'), lines[8])
        self.assertEqual(lines[-1], f'Would POST {edit}:commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW '
                                    f'(edits.commit) if anything differs, else DELETE {edit} (edits.delete)')

    def test_without_sending_for_review(self):
        result = run_script(self.arguments() + ['--changes-not-sent-for-review', '--dry-run'], self.tmp)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f':commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW{NOT_SENT} (edits.commit), which does not '
                      'send the changes for review if anything differs', result.stdout.splitlines()[-1])

    def test_the_repository_s_listing(self):
        result = run_script(['--dry-run'], self.tmp)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        for name in (f'{images_of("en-US")}/phoneScreenshots/01-overview.png',
                     f'{images_of("de-DE")}/tenInchScreenshots/01-list-detail.png', ICON, FEATURE_GRAPHIC):
            with self.subTest(name):
                self.assertIn(f'{name} ({os.path.getsize(os.path.join(ROOT, name))} bytes)', result.stdout)


@unittest.skipUnless(OPENSSL, 'openssl is missing')
class UploadTest(Fixture):
    @classmethod
    def setUpClass(cls):
        cls.keys = tempfile.mkdtemp()
        cls.private_key, cls.public_key = generate_key(cls.keys)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.keys)

    def setUp(self):
        super().setUp()
        self.fake = FakeListingPlay(self.public_key)
        self.addCleanup(self.fake.close)
        self.account = os.path.join(self.tmp, 'play-listing.json')
        write_service_account(self.account, self.fake.token_uri, self.private_key)

    def upload(self, flags=(), extra_env=None, clear=True):
        if clear:
            self.fake.requests.clear()
        result = run_script(self.arguments(api_root=self.fake.root, account=self.account) + list(flags), self.tmp,
                            extra_env)
        output = result.stdout + result.stderr
        unmasked = '\n'.join(line for line in output.splitlines() if not line.startswith('::add-mask::'))
        self.assertNotIn(self.fake.token, unmasked)
        for assertion in self.fake.assertions:
            self.assertNotIn(assertion.rsplit('.', 1)[-1], output)
        for line in self.private_key.splitlines():
            if line and not line.startswith('-----'):
                self.assertNotIn(line, output)
        self.assertEqual(self.fake.token_problems, [])
        return result

    def first_upload(self):
        result = self.upload()
        self.assertEqual(result.returncode, 0, result.stderr)
        return result

    def kinds(self):
        return self.fake.kinds()

    def sent(self, kind):
        return [(request['language'], request['image_type']) for request in self.fake.requests
                if request['kind'] == kind]

    def uploads(self, language, image_type):
        return [request['body'] for request in self.fake.requests
                if request['kind'] == 'images-upload' and request['language'] == language
                and request['image_type'] == image_type]

    def assert_matches_play(self):
        for (language, image_type), files in local_images(self.root).items():
            with self.subTest(language=language, image_type=image_type):
                self.assertEqual(self.fake.hashes(language, image_type),
                                 [hashlib.sha256(data).hexdigest() for data in files])

    def test_the_first_run_sends_everything_in_order(self):
        result = self.first_upload()
        images = local_images(self.root)
        self.assertEqual(self.kinds(), first_run(images))
        self.assertEqual(self.fake.request('insert')['body'], b'{}')
        for language in LANGUAGES:
            for image_type in IMAGE_TYPES:
                with self.subTest(language=language, image_type=image_type):
                    self.assertEqual(self.uploads(language, image_type), images[(language, image_type)])
        self.assertEqual({request['content_type'] for request in self.fake.requests
                          if request['kind'] == 'images-upload'}, {'image/png'})
        updates = [request for request in self.fake.requests if request['kind'] == 'listing-update']
        self.assertEqual([json.loads(request['body']) for request in updates],
                         [{'language': language, **TEXTS} for language in LANGUAGES])
        self.assertEqual({request['content_type'] for request in updates}, {'application/json'})
        self.assertEqual(self.fake.request('commit')['path'], COMMIT)
        self.assertEqual(self.fake.listings, {language: {'language': language, **TEXTS} for language in LANGUAGES})
        self.assert_matches_play()
        self.assertEqual(result.stderr, '')
        changed = 'texts (title, shortDescription, fullDescription), phoneScreenshots, tenInchScreenshots, icon, ' \
                  'featureGraphic'
        self.assertIn(f'Committed the store listing of io.vikunja.app on Google Play:\n  en-US: {changed}\n'
                      f'  de-DE: {changed}\n', result.stdout)

    def test_a_second_run_sends_nothing(self):
        self.first_upload()
        result = self.upload()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.kinds(), UNCHANGED)
        self.assertEqual(self.fake.request('delete')['path'], f'{API}/edits/{EDIT}')
        self.assertIn('The listing on Google Play already matches the repository: nothing was sent\n', result.stdout)
        self.assertNotIn('Committed', result.stdout)
        self.assertEqual(result.stderr, '')

    def test_a_changed_text_sends_only_its_listing_and_keeps_the_video(self):
        self.first_upload()
        self.fake.listings['de-DE']['video'] = VIDEO
        self.tree.write('fastlane/metadata/android/de-DE/short_description.txt', 'Aufgaben offline, mit Erinnerungen\n')
        result = self.upload()
        self.assertEqual(result.returncode, 0, result.stderr)
        images = ['images-list'] * len(IMAGE_TYPES)
        self.assertEqual(self.kinds(), ['token', 'insert', 'details', 'listing-get', *images, 'listing-get',
                                        'listing-update', *images, 'commit'])
        expected = {'language': 'de-DE', **TEXTS, 'shortDescription': 'Aufgaben offline, mit Erinnerungen',
                    'video': VIDEO}
        self.assertEqual(json.loads(self.fake.request('listing-update')['body']), expected)
        self.assertEqual(self.fake.request('listing-update')['path'], f'{API}/edits/{EDIT}/listings/de-DE')
        self.assertEqual(self.fake.listings['de-DE'], expected)
        self.assertIn('  en-US: unchanged\n  de-DE: texts (shortDescription)\n', result.stdout)

    def test_a_changed_or_reordered_screenshot_replaces_only_its_type(self):
        self.first_upload()
        self.tree.write(f'{images_of("en-US")}/tenInchScreenshots/02-kanban.png', png(2560, 1440, text=b'new board'))
        result = self.upload()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(set(self.sent('images-deleteall')), {('en-US', 'tenInchScreenshots')})
        self.assertEqual(self.uploads('en-US', 'tenInchScreenshots'),
                         local_images(self.root)[('en-US', 'tenInchScreenshots')])
        self.assertEqual(set(self.sent('images-upload')), {('en-US', 'tenInchScreenshots')})
        self.assertEqual(self.kinds()[-1], 'commit')
        self.assertIn('  en-US: tenInchScreenshots\n  de-DE: unchanged\n', result.stdout)
        self.assert_matches_play()

        phones = f'{images_of("de-DE")}/phoneScreenshots'
        first, second = (self.path(f'{phones}/{name}') for name in ('01-overview.png', '02-project-list.png'))
        first_bytes, second_bytes = read_bytes(first), read_bytes(second)
        self.tree.write(f'{phones}/01-overview.png', second_bytes)
        self.tree.write(f'{phones}/02-project-list.png', first_bytes)
        result = self.upload()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(set(self.sent('images-deleteall')), {('de-DE', 'phoneScreenshots')})
        self.assertEqual(set(self.sent('images-upload')), {('de-DE', 'phoneScreenshots')})
        self.assertEqual(self.uploads('de-DE', 'phoneScreenshots')[:2], [second_bytes, first_bytes])
        self.assertEqual(len(self.uploads('de-DE', 'phoneScreenshots')), 8)
        self.assert_matches_play()

    def test_a_language_s_own_graphic_takes_the_place_of_branding_s(self):
        own = png(1024, 500, text=b'Vikunja in German')
        self.tree.write(f'{images_of("de-DE")}/featureGraphic.png', own)
        self.first_upload()
        self.assertEqual(self.uploads('de-DE', 'featureGraphic'), [own])
        self.assertEqual(self.uploads('en-US', 'featureGraphic'), [read_bytes(self.path(FEATURE_GRAPHIC))])
        self.assertEqual(self.uploads('de-DE', 'icon'), [read_bytes(self.path(ICON))])

    def test_languages_play_has_beyond_the_repository_stay(self):
        french = {'language': 'fr-FR', 'title': 'Vikunja', 'shortDescription': 'Tâches', 'fullDescription': 'Tâches.'}
        self.fake.listings['fr-FR'] = french
        self.fake.images[('fr-FR', 'phoneScreenshots')] = [{'id': '1', 'sha256': 'a' * 64}]
        self.first_upload()
        self.assertEqual({request.get('language') for request in self.fake.requests} - {None}, set(LANGUAGES))
        self.assertEqual(self.fake.listings['fr-FR'], french)
        self.assertEqual(self.fake.hashes('fr-FR', 'phoneScreenshots'), ['a' * 64])

    def test_an_upload_answering_another_sha256_fails(self):
        self.fake.answered_sha256 = '0' * 64
        result = self.upload()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.kinds()[-2:], ['images-upload', 'delete'])
        self.assertEqual(self.kinds().count('images-upload'), 1)
        self.assertNotIn('commit', self.kinds())
        path = f'{images_of("en-US")}/phoneScreenshots/01-overview.png'
        digest = hashlib.sha256(read_bytes(self.path(path))).hexdigest()
        self.assertEqual(result.stderr, f'error: images.upload answered sha256 {"0" * 64} for {path}, which has '
                                        f'{digest}: Play changed the image, so every run would upload it again\n')
        self.assertEqual((self.fake.listings, self.fake.images), ({}, {}))

    def test_a_failed_upload_deletes_the_edit_and_commits_nothing(self):
        self.fake.errors['images-upload'] = (500, {'error': {'code': 500, 'message': 'Internal error encountered.'}})
        result = self.upload()
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.kinds()[-2:], ['images-upload', 'delete'])
        self.assertNotIn('commit', self.kinds())
        self.assertEqual(result.stderr, 'error: images.upload answered HTTP 500: Internal error encountered.\n')
        self.assertEqual((self.fake.listings, self.fake.images), ({}, {}))

    def assert_hint(self, result, answer, *texts):
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.kinds()[-2:], ['commit', 'delete'])
        self.assertNotIn('Committed', result.stdout)
        error = result.stderr.splitlines()
        self.assertEqual(error[0], f"error: edits.commit answered HTTP 400: {answer[1]['error']['message']}")
        self.assertEqual(len(error), 2, result.stderr)
        for text in texts:
            self.assertIn(text, error[1])
        self.assertEqual((self.fake.listings, self.fake.images), ({}, {}))
        return error[1]

    def test_review_refused_names_what_to_do(self):
        self.fake.review_refused = True
        result = self.upload()
        self.assertEqual(self.fake.request('commit')['path'], COMMIT)
        self.assert_hint(result, REVIEW_REFUSED, 'nothing was committed',
                         'Play Console for review (Publishing overview) and re-run', '--changes-not-sent-for-review',
                         'in the workflow "Store listing" the repository variable '
                         'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW=true', f'({SECTION})')

    def test_not_sending_for_review_refused_once_review_is_automatic(self):
        result = self.upload(flags=['--changes-not-sent-for-review'])
        self.assertEqual(self.fake.request('commit')['path'], COMMIT + NOT_SENT)
        hint = self.assert_hint(result, REVIEW_AUTOMATIC, 'Play sends changes for review automatically again',
                                'nothing was committed', 'delete the repository variable '
                                'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW) and re-run', f'({SECTION})')
        self.assertNotIn('=true', hint)

    def test_changes_in_review_are_never_cancelled(self):
        # Google's documented answer, and the same answer reworded: the reason still names it.
        for message in ('You already have changes in review. Cancel this review or wait for it to complete before '
                        'you try again. See https://developers.google.com/android-publisher/api-ref/rest/v3/'
                        'applications.tracks.releases',
                        'Your app has changes that are being reviewed.'):
            with self.subTest(message):
                answer = (400, {'error': {'code': 400, 'message': message, 'status': 'FAILED_PRECONDITION',
                                          'details': [{'@type': 'type.googleapis.com/google.rpc.ErrorInfo',
                                                       'reason': 'CHANGES_ALREADY_IN_REVIEW',
                                                       'domain': 'androidpublisher.googleapis.com'}]}})
                self.fake.in_review = answer
                self.assert_hint(self.upload(), answer, 'Changes are in review on Google Play, which the listing '
                                 'never cancels, so nothing was committed', 'once the review is done', f'({SECTION})')
                self.assertFalse(self.fake.cancelled_review)

    def test_another_commit_error_has_no_hint(self):
        for status in (None, 'FAILED_PRECONDITION'):
            self.fake.errors['commit'] = (400, {'error': {'code': 400, 'status': status,
                                                          'message': 'Request contains an invalid argument.'}})
            for flags in ([], ['--changes-not-sent-for-review']):
                with self.subTest(status=status, flags=flags):
                    result = self.upload(flags=flags)
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stderr,
                                     'error: edits.commit answered HTTP 400: Request contains an invalid argument.\n')
                    self.assertEqual(self.kinds()[-2:], ['commit', 'delete'])

    def test_committed_without_sending_for_review(self):
        self.fake.review_refused = True
        for actions in ('false', 'true'):
            with self.subTest(github_actions=actions):
                self.fake.listings, self.fake.images = {}, {}
                result = self.upload(['--changes-not-sent-for-review'], {'GITHUB_ACTIONS': actions})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.fake.request('commit')['path'], COMMIT + NOT_SENT)
                self.assertIn('Committed the store listing of io.vikunja.app on Google Play, without sending it for '
                              'review:\n', result.stdout)
                reminder = 'send the store listing for review in the Play Console (Publishing overview)'
                self.assertEqual(result.stderr, f'warning: {reminder}\n')
                self.assertEqual(f'::warning title=Not sent for review on Google Play::{reminder}' in
                                 result.stdout.splitlines(), actions == 'true')

    def test_old_screenshots_of_a_type_without_files_stay_with_a_warning(self):
        old = [{'id': '1', 'sha256': 'a' * 64}, {'id': '2', 'sha256': 'b' * 64}]
        self.fake.listings['en-US'] = {'language': 'en-US', **TEXTS}
        self.fake.images[('en-US', 'sevenInchScreenshots')] = old
        result = self.first_upload()
        self.assertEqual(result.stderr, 'warning: Google Play has 2 sevenInchScreenshots of en-US that the repository '
                                        'has none of; they stay: remove them in the Play Console if they are '
                                        'outdated\n')
        self.assertNotIn(('en-US', 'sevenInchScreenshots'), self.sent('images-deleteall'))
        self.assertEqual(self.fake.images[('en-US', 'sevenInchScreenshots')], old)
        self.assertEqual(self.kinds()[-1], 'commit')

    def test_the_default_language_should_be_english(self):
        for details, shown in (({'defaultLanguage': 'de-DE'}, 'de-DE'), ({}, 'unset')):
            with self.subTest(details=details):
                self.fake.listings, self.fake.images = {}, {}
                self.fake.details = details
                result = self.upload()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stderr, f'warning: the default language of the listing on Google Play is '
                                                f'{shown}; it should be en-US: change it in the Play Console '
                                                '(docs/store-listing.md)\n')
                self.assertEqual(self.kinds()[-1], 'commit')

    def test_the_token_is_masked_first_on_github_actions(self):
        result = self.upload(extra_env={'GITHUB_ACTIONS': 'true'})
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertEqual(lines[0], f'::add-mask::{self.fake.token}')
        self.assertNotIn(self.fake.token, '\n'.join(lines[1:]) + result.stderr)
        self.fake.listings, self.fake.images = {}, {}
        self.assertNotIn('::add-mask::', self.upload().stdout)


class WrapperFixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        for directory in ('home', 'temp', 'runner'):
            os.mkdir(os.path.join(self.tmp, directory))

    def wrapper(self, *arguments, **env):
        full = {'PATH': os.environ.get('PATH', os.defpath), 'HOME': os.path.join(self.tmp, 'home'),
                'TMPDIR': os.path.join(self.tmp, 'temp'), 'RUNNER_TEMP': os.path.join(self.tmp, 'runner'),
                'no_proxy': '*', **env}
        result = subprocess.run(['bash', WRAPPER, *arguments], env=full, capture_output=True, text=True, timeout=300)
        for directory in ('temp', 'runner'):
            self.assertEqual(os.listdir(os.path.join(self.tmp, directory)), [], f'left behind in {directory}')
        return result

    def python_shim(self):
        """PATH with a python3 first that logs whether it was started with the key in its environment."""
        shims = os.path.join(self.tmp, 'shims')
        os.makedirs(shims, exist_ok=True)
        self.shim_log = os.path.join(self.tmp, 'python3.log')
        shim = os.path.join(shims, 'python3')
        with open(shim, 'w', encoding='utf-8') as handle:
            handle.write(f'#!{sys.executable}\nimport os, sys\n'
                         f'with open({self.shim_log!r}, "a") as log:\n'
                         f'    log.write(str({SECRET!r} in os.environ) + "\\n")\n'
                         'os.execv(sys.executable, [sys.executable, *sys.argv[1:]])\n')
        os.chmod(shim, 0o755)
        return f'{shims}{os.pathsep}{os.environ.get("PATH", os.defpath)}'

    def assert_python_never_saw_the_key(self):
        with open(self.shim_log, encoding='utf-8') as handle:
            started = handle.read().splitlines()
        os.remove(self.shim_log)
        self.assertTrue(started)
        self.assertEqual(set(started), {'False'})


class WrapperTest(WrapperFixture):
    def test_usage(self):
        for arguments in ((), ('sync',), ('--dry-run',), ('--dry-run', 'upload'), ('scope', '--dry-run'),
                          ('upload', '--dry-run', 'scope'), ('upload', 'scope')):
            with self.subTest(arguments=arguments):
                result = self.wrapper(*arguments)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stderr, 'usage: tool/ci/play_listing.sh scope|upload [--dry-run]\n')

    def test_scope(self):
        result = self.wrapper('scope', OUTSIDE_STORE_LISTING_ENVIRONMENT='false')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, 'The Play listing key is not readable outside the environment store-listing.\n')
        result = self.wrapper('scope', OUTSIDE_STORE_LISTING_ENVIRONMENT='true', **OFFICIAL)
        self.assertEqual(result.returncode, 1)
        (line,) = result.stdout.splitlines()
        self.assertTrue(line.startswith('::error title=Play listing key outside its environment::go-vikunja/app can '
                                        f'read {SECRET} as a repository or organisation secret'), line)
        self.assertIn('remove the repository from the access list of the organisation secret', line)
        self.assertIn('keep the key in the environment store-listing only (docs/releasing.md)', line)
        for value in (None, '', 'True', '1', 'false '):
            with self.subTest(value=value):
                env = {} if value is None else {'OUTSIDE_STORE_LISTING_ENVIRONMENT': value}
                result = self.wrapper('scope', **env)
                self.assertEqual(result.returncode, 1)
                self.assertIn('not true or false', result.stderr)

    def test_uploads_only_on_main_of_the_official_repository(self):
        for change in ({'GITHUB_REPOSITORY': 'someone/app'}, {'GITHUB_REPOSITORY_ID': '1'},
                       {'GITHUB_REF': 'refs/heads/feature'}, {'GITHUB_REF': 'refs/tags/v1.0.0'},
                       {'GITHUB_ACTIONS': 'false'}):
            with self.subTest(change=change):
                result = self.wrapper('upload', **{**OFFICIAL, SECRET: '{"type": "service_account"}', **change})
                self.assertEqual(result.returncode, 1)
                self.assertEqual(result.stdout, '')
                message = ' '.join(result.stderr.split())
                self.assertIn('error: only a run on main of go-vikunja/app (id 1468952826) on GitHub Actions uploads '
                              'the listing', message)
                self.assertIn('try upload --dry-run', message)

    def test_the_dry_run_runs_anywhere(self):
        for value, query in (('true', NOT_SENT), ('false', ''), ('', ''), (None, '')):
            with self.subTest(value=value):
                env = {} if value is None else {'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW': value}
                result = self.wrapper('upload', '--dry-run', **env)
                self.assertEqual(result.returncode, 0, result.stderr)
                lines = result.stdout.splitlines()
                self.assertTrue(all(line.startswith('Would ') for line in lines), lines)
                self.assertIn(f':commit?changesInReviewBehavior=ERROR_IF_IN_REVIEW{query} (edits.commit)', lines[-1])
                self.assertEqual('changesNotSentForReview' in lines[-1], value == 'true')

    def test_python_never_sees_the_key(self):
        result = self.wrapper('upload', '--dry-run', PATH=self.python_shim(), **{SECRET: '{"type": "service_account"}'})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_python_never_saw_the_key()

    def test_the_variable_is_true_or_false(self):
        for value in ('True', 'yes', '1', 'true '):
            with self.subTest(value=value):
                for arguments, env in ((('upload', '--dry-run'), {}), (('upload',), OFFICIAL)):
                    result = self.wrapper(*arguments, **env, VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW=value)
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stderr, f'error: VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW ({value}) '
                                                    'is neither true nor false\n')
                    self.assertEqual(result.stdout, '')

    def test_an_official_run_needs_the_key(self):
        for env in ({}, {SECRET: ''}):
            with self.subTest(env=env):
                result = self.wrapper('upload', **OFFICIAL, **env)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(' '.join(result.stderr.split()),
                                 f'error: {SECRET} is empty: it is the secret of the environment store-listing '
                                 '(docs/releasing.md)')


@unittest.skipUnless(OPENSSL, 'openssl is missing')
class WrapperUploadTest(WrapperFixture):
    @classmethod
    def setUpClass(cls):
        cls.keys = tempfile.mkdtemp()
        cls.private_key, cls.public_key = generate_key(cls.keys)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.keys)

    def test_an_official_run_uploads_the_repository_s_listing(self):
        for value, query in (('true', NOT_SENT), ('', '')):
            with self.subTest(value=value):
                fake = FakeListingPlay(self.public_key)
                self.addCleanup(fake.close)
                fake.review_refused = value == 'true'
                account = write_service_account(os.path.join(self.tmp, 'account.json'), fake.token_uri,
                                                self.private_key)
                result = self.wrapper('upload', **OFFICIAL, **{SECRET: account, 'VIKUNJA_APP_PLAY_API_ROOT': fake.root,
                                                               'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW': value,
                                                               'PATH': self.python_shim()})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assert_python_never_saw_the_key()
                self.assertEqual(fake.token_problems, [])
                self.assertEqual(fake.kinds(), first_run(local_images(ROOT)))
                self.assertEqual(fake.request('commit')['path'], COMMIT + query)
                output = result.stdout + result.stderr
                self.assertNotIn(fake.token, '\n'.join(line for line in output.splitlines()
                                                      if not line.startswith('::add-mask::')))
                for line in self.private_key.splitlines():
                    if line and not line.startswith('-----'):
                        self.assertNotIn(line, output)
                self.assertEqual('::warning title=Not sent for review on Google Play::send the store listing for '
                                 'review in the Play Console (Publishing overview)' in result.stdout.splitlines(),
                                 value == 'true')


if __name__ == '__main__':
    unittest.main()
