"""Tests tool/ci/asc_listing.py through its command line against a fake App
Store Connect API on 127.0.0.1, and tool/ci/asc_listing.sh around it. The
networked tests need openssl for the per-run test key and are skipped
without it."""
import base64
import copy
import hashlib
import http.server
import itertools
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.parse

from test_check_store_metadata import Tree, png
from test_play_upload import OPENSSL, LocalServer

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, 'tool/ci/asc_listing.py')
WRAPPER = os.path.join(ROOT, 'tool/ci/asc_listing.sh')
KEY_ID = 'ABC123DEF4'
ISSUER = '57246542-96fe-1a63-e053-0824d011072a'
SECRETS = ('VIKUNJA_APP_ASC_LISTING_KEY_ID', 'VIKUNJA_APP_ASC_LISTING_ISSUER_ID', 'VIKUNJA_APP_ASC_LISTING_KEY_P8')
OFFICIAL = {'GITHUB_ACTIONS': 'true', 'GITHUB_REPOSITORY': 'go-vikunja/app', 'GITHUB_REPOSITORY_ID': '1468952826',
            'GITHUB_REF': 'refs/heads/main'}
LOCALES = ('en-US', 'de-DE')
LARGE, MEDIUM, IPAD = 'IPHONE_DYNAMIC_ISLAND_LARGE_PROFILE', 'IPHONE_DYNAMIC_ISLAND_MEDIUM_PROFILE', 'IPAD_13_PROFILE'
SIZES = {LARGE: (1320, 2868), MEDIUM: (1206, 2622), IPAD: (2064, 2752)}
SCREENSHOT_FILES = {LARGE: '01-x-1320x2868.png', MEDIUM: '01-x-1206x2622.png', IPAD: '01-x-2064x2752.png'}
WRITES = {'POST', 'PATCH', 'PUT', 'DELETE'}


def unb64url(text):
    return base64.urlsafe_b64decode(text + '=' * (-len(text) % 4))


def der_integer(value):
    value = value.lstrip(b'\x00') or b'\x00'
    if value[0] & 0x80:
        value = b'\x00' + value
    return b'\x02' + bytes([len(value)]) + value


def generate_key(directory):
    """(PEM of a new P-256 private key in PKCS#8, as Apple's .p8 is, path of its public key)."""
    key = os.path.join(directory, 'key.p8')
    public = os.path.join(directory, 'public.pem')
    subprocess.run([OPENSSL, 'genpkey', '-algorithm', 'EC', '-pkeyopt', 'ec_paramgen_curve:P-256', '-out', key],
                   check=True, capture_output=True)
    subprocess.run([OPENSSL, 'pkey', '-in', key, '-pubout', '-out', public], check=True, capture_output=True)
    with open(key, encoding='ascii') as f:
        pem = f.read()
    os.remove(key)
    return pem, public


def png_size(data):
    return int.from_bytes(data[16:20], 'big'), int.from_bytes(data[20:24], 'big')


def file_name(data):
    return hashlib.sha256(data).hexdigest()[:32] + '.png'


class FakeAppStore:
    """App Store Connect's calls that the listing makes. Records every request
    as (method, path, kind); `versions`, `version_languages` (by version id,
    then locale), `infos`, `info_languages`, `images` and `placements` are
    its state. A token must be valid for the key, or the request answers 401.
    `failing` makes processing fail; `page_size` splits every list, whose
    next page is on `link_root` when it is set."""

    def __init__(self, public_key):
        self.public_key = public_key
        self.requests = []
        self.token_problems = []
        self.verified = set()
        self.ids = itertools.count(1)
        self.app = {'type': 'apps', 'id': 'app-1', 'attributes': {'bundleId': 'io.vikunja.app',
                                                                  'primaryLocale': 'en-US'}}
        self.version = self.resource('appStoreVersions', versionString='1.0', appVersionState='PREPARE_FOR_SUBMISSION',
                                     copyright=None)
        self.versions = [self.version]
        self.version_languages = {}
        self.infos = [self.resource('appInfos', state='PREPARE_FOR_SUBMISSION')]
        self.info_languages = {}
        self.images = {}
        self.uploads = {}
        self.placements = {}
        self.failing = False
        self.page_size = 200
        self.link_root = None
        self.server = LocalServer(('127.0.0.1', 0), self._handler())
        self.root = f'http://127.0.0.1:{self.server.server_address[1]}'
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={'poll_interval': 0.05}, daemon=True)
        self.thread.start()

    def resource(self, kind, **attributes):
        return {'type': kind, 'id': f'{kind}-{next(self.ids)}', 'attributes': attributes}

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def kinds(self):
        return [kind for _, _, kind in self.requests]

    def writes(self):
        return [kind for method, _, kind in self.requests if method in WRITES]

    def screenshots(self, locale, group):
        """The file names that the version's language shows in the group, in order."""
        language = self.version_languages.get(self.version['id'], {}).get(locale)
        if not language:
            return []
        found = sorted((placement for placement in self.placements.values()
                        if placement['localization'] == language['id'] and placement['group'] == group),
                       key=lambda placement: placement['position'])
        return [self.images[placement['image']]['attributes']['fileName'] for placement in found]

    def reference(self):
        specs = [{'specId': f'spec-{group}', 'dimensions': {'minWidth': width, 'maxWidth': width, 'minHeight': height,
                                                            'maxHeight': height}}
                 for group, (width, height) in SIZES.items()]
        return {'features': [{'featureId': 'APP_STORE_VERSIONS', 'placementPolicies': [
                    {'placementType': 'APP_SCREENSHOT', 'groupLimits': [{'groupIds': list(SIZES), 'maxCount': 10}]},
                    {'placementType': 'APP_PREVIEW', 'groupLimits': [{'groupIds': list(SIZES), 'maxCount': 3}]}]}],
                'placementProfileGroups': [
                    {'placementProfileGroupId': LARGE, 'platform': 'IPHONE_APP_STORE'},
                    {'placementProfileGroupId': MEDIUM, 'platform': 'IPHONE_APP_STORE'},
                    {'placementProfileGroupId': IPAD, 'platform': 'IPAD_APP_STORE'},
                    {'placementProfileGroupId': 'IMESSAGE_' + LARGE, 'platform': 'IMESSAGE_APP_STORE'}],
                'imageSpecs': specs,
                'placementTypes': [{'placementTypeId': 'APP_SCREENSHOT', 'specMappings': [
                    {'placementGroupId': group, 'specs': [f'spec-{group}']} for group in SIZES]},
                    {'placementTypeId': 'IMESSAGE_APP_SCREENSHOT', 'specMappings': [
                        {'placementGroupId': 'IMESSAGE_' + LARGE, 'specs': [f'spec-{LARGE}']}]}]}

    def _handler(self):
        fake = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def _answer(self):
                length = int(self.headers.get('Content-Length') or 0)
                body = self.rfile.read(length) if length else b''
                status, answer = fake.handle(self.command, self.path, self.headers, body)
                data = b'' if answer is None else json.dumps(answer).encode()
                self.send_response(status)
                if data:
                    self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = _answer

        return Handler

    def _token_ok(self, header):
        if not header or not header.startswith('Bearer '):
            return False
        token = header[len('Bearer '):]
        if token in self.verified:
            return True
        try:
            head, claims, signature = token.split('.')
            header_json, claims_json = json.loads(unb64url(head)), json.loads(unb64url(claims))
            raw = unb64url(signature)
        except ValueError:
            self.token_problems.append('malformed')
            return False
        problems = []
        if header_json != {'alg': 'ES256', 'kid': KEY_ID, 'typ': 'JWT'}:
            problems.append(f'header {header_json}')
        if claims_json.get('iss') != ISSUER or claims_json.get('aud') != 'appstoreconnect-v1':
            problems.append(f'claims {claims_json}')
        if not 0 < claims_json.get('exp', 0) - claims_json.get('iat', 0) <= 1200:
            problems.append('lifetime')
        if len(raw) != 64:
            problems.append('signature length')
        else:
            der = der_integer(raw[:32]) + der_integer(raw[32:])
            with tempfile.TemporaryDirectory() as directory:
                signed, sig = os.path.join(directory, 'input'), os.path.join(directory, 'sig')
                with open(signed, 'wb') as f:
                    f.write(f'{head}.{claims}'.encode())
                with open(sig, 'wb') as f:
                    f.write(b'\x30' + bytes([len(der)]) + der)
                result = subprocess.run([OPENSSL, 'dgst', '-sha256', '-verify', self.public_key, '-signature', sig,
                                         signed], capture_output=True)
                if result.returncode != 0:
                    problems.append('signature')
        self.token_problems += problems
        if not problems:
            self.verified.add(token)
        return not problems

    def page(self, items, query, path, included=None):
        start = int(query.get('cursor', ['0'])[0])
        answer = {'data': items[start:start + self.page_size]}
        if start + self.page_size < len(items):
            rest = {key: value[0] for key, value in query.items() if key != 'cursor'}
            following = urllib.parse.urlencode({**rest, 'cursor': start + self.page_size})
            answer['links'] = {'next': f'{self.link_root or self.root}{path}?{following}'}
        if included is not None:
            answer['included'] = included
        return 200, answer

    def handle(self, method, raw_path, headers, body):
        parts = urllib.parse.urlsplit(raw_path)
        path, query = parts.path, urllib.parse.parse_qs(parts.query)
        payload = json.loads(body) if body and method != 'PUT' else None
        if method == 'PUT' and path.startswith('/upload/'):
            self.requests.append((method, path, 'upload'))
            if headers.get('Authorization'):
                self.token_problems.append('the upload carried the token')
                return 400, None
            self.uploads[path.rsplit('/', 1)[1]] = body
            return 200, None
        kind, status, answer = self.route(method, path, query, payload)
        self.requests.append((method, path, kind))
        if not self._token_ok(headers.get('Authorization')):
            return 401, {'errors': [{'status': '401', 'code': 'NOT_AUTHORIZED', 'detail': 'bad token'}]}
        return status, answer

    def route(self, method, path, query, payload):
        attributes = (payload or {}).get('data', {}).get('attributes', {})
        relationships = (payload or {}).get('data', {}).get('relationships', {})
        if (method, path) == ('GET', '/v1/apps'):
            return ('apps',) + self.page([self.app] if query.get('filter[bundleId]') == ['io.vikunja.app'] else [],
                                         query, path)
        if (method, path) == ('GET', '/v1/apps/app-1/appStoreVersions'):
            return ('versions',) + self.page(self.versions, query, path)
        match = re.fullmatch(r'/v1/appStoreVersions/([\w-]+)/appStoreVersionLocalizations', path)
        if match and method == 'GET':
            return ('version-languages',) + self.page(list(self.version_languages.get(match[1], {}).values()), query,
                                                      path)
        if (method, path) == ('POST', '/v1/appStoreVersionLocalizations'):
            version_id = relationships['appStoreVersion']['data']['id']
            created = self.resource('appStoreVersionLocalizations', **attributes)
            self.version_languages.setdefault(version_id, {})[attributes['locale']] = created
            return 'version-language-create', 201, {'data': created}
        match = re.fullmatch(r'/v1/appStoreVersionLocalizations/([\w-]+)', path)
        if match and method == 'PATCH':
            for languages in self.version_languages.values():
                for language in languages.values():
                    if language['id'] == match[1]:
                        if 'whatsNew' in attributes and not any(
                                version['attributes']['appVersionState'] == 'READY_FOR_DISTRIBUTION'
                                for version in self.versions):
                            return 'version-language-update', 409, {'errors': [{
                                'code': 'STATE_ERROR', 'detail': 'whatsNew cannot be edited at this time'}]}
                        language['attributes'].update(attributes)
                        return 'version-language-update', 200, {'data': language}
        match = re.fullmatch(r'/v1/appStoreVersions/([\w-]+)', path)
        if match and method == 'PATCH':
            version = next(version for version in self.versions if version['id'] == match[1])
            version['attributes'].update(attributes)
            return 'version-update', 200, {'data': version}
        if (method, path) == ('GET', '/v1/apps/app-1/appInfos'):
            return ('infos',) + self.page(self.infos, query, path)
        match = re.fullmatch(r'/v1/appInfos/([\w-]+)/appInfoLocalizations', path)
        if match and method == 'GET':
            return ('info-languages',) + self.page(list(self.info_languages.get(match[1], {}).values()), query, path)
        if (method, path) == ('POST', '/v1/appInfoLocalizations'):
            created = self.resource('appInfoLocalizations', **attributes)
            self.info_languages.setdefault(relationships['appInfo']['data']['id'], {})[attributes['locale']] = created
            return 'info-language-create', 201, {'data': created}
        match = re.fullmatch(r'/v1/appInfoLocalizations/([\w-]+)', path)
        if match and method == 'PATCH':
            for languages in self.info_languages.values():
                for language in languages.values():
                    if language['id'] == match[1]:
                        language['attributes'].update(attributes)
                        return 'info-language-update', 200, {'data': language}
        if (method, path) == ('GET', '/v1/appAssetLibraryRefData'):
            return 'reference', 200, {'data': [{'type': 'appAssetLibraryRefData', 'id': 'ref',
                                                'attributes': self.reference()}]}
        if (method, path) == ('GET', '/v1/apps/app-1/assetLibrary'):
            return 'library', 200, {'data': {'type': 'appAssetLibraries', 'id': 'library-1'}}
        if (method, path) == ('GET', '/v1/appAssetLibraries/library-1/images'):
            return ('images',) + self.page([{'type': 'appAssetLibraryImages', 'id': image['id'],
                                             'attributes': {key: image['attributes'].get(key)
                                                            for key in ('fileName', 'state', 'specId')}}
                                            for image in self.images.values()], query, path)
        if (method, path) == ('POST', '/v1/appAssetLibraryImages'):
            image = self.resource('appAssetLibraryImages', state='AWAITING_UPLOAD', specId=None, **attributes)
            image['attributes']['uploadOperations'] = [{'method': 'PUT', 'url': f'{self.root}/upload/{image["id"]}',
                                                        'offset': 0, 'length': attributes['fileSize'],
                                                        'requestHeaders': [{'name': 'Content-Type',
                                                                            'value': 'image/png'}]}]
            self.images[image['id']] = image
            return 'image-reserve', 201, {'data': image}
        match = re.fullmatch(r'/v1/appAssetLibraryImages/([\w-]+)', path)
        if match and method == 'PATCH':
            image = self.images[match[1]]
            size = png_size(self.uploads.get(match[1], b'\0' * 24))
            group = next((group for group, dimensions in SIZES.items() if dimensions == size), None)
            image['attributes']['state'] = 'FAILED' if self.failing else 'UPLOAD_COMPLETE'
            image['attributes']['specId'] = f'spec-{group}' if group else 'spec-unknown'
            if self.failing:
                image['attributes']['stateDetails'] = [{'code': 'IMAGE_INCORRECT_DIMENSIONS'}]
            return 'image-commit', 200, {'data': image}
        if match and method == 'GET':
            image = self.images[match[1]]
            if image['attributes']['state'] == 'UPLOAD_COMPLETE':
                image['attributes']['state'] = 'PREPARE_FOR_SUBMISSION'
            return 'image-get', 200, {'data': image}
        match = re.fullmatch(r'/v1/appStoreVersionLocalizations/([\w-]+)/placements', path)
        if match and method == 'GET':
            group = query.get('filter[placementGroup]', [None])[0]
            found = sorted((placement for placement in self.placements.values()
                            if placement['localization'] == match[1] and placement['group'] == group),
                           key=lambda placement: placement['position'])
            data = [{'type': 'appAssetLibraryPlacements', 'id': placement['id'],
                     'relationships': {'image': {'data': {'type': 'appAssetLibraryImages',
                                                          'id': placement['image']}}}} for placement in found]
            included = [{'type': 'appAssetLibraryImages', 'id': placement['image'],
                         'attributes': {'fileName': self.images[placement['image']]['attributes']['fileName']}}
                        for placement in found]
            return ('placements',) + self.page(data, query, path, included)
        if (method, path) == ('POST', '/v1/appAssetLibraryPlacements'):
            image = relationships['image']['data']['id']
            if self.images[image]['attributes']['state'] != 'PREPARE_FOR_SUBMISSION':
                return 'placement-create', 409, {'errors': [{'code': 'STATE_ERROR', 'detail': 'not processed'}]}
            placement = {'id': f'placement-{next(self.ids)}', 'image': image, 'group': attributes['placementGroup'],
                         'localization': relationships['appStoreVersionLocalization']['data']['id'], 'position': 99}
            self.placements[placement['id']] = placement
            return 'placement-create', 201, {'data': {'type': 'appAssetLibraryPlacements', 'id': placement['id']}}
        match = re.fullmatch(r'/v1/appAssetLibraryPlacements/([\w-]+)', path)
        if match and method == 'DELETE':
            del self.placements[match[1]]
            return 'placement-delete', 204, None
        if (method, path) == ('POST', '/v1/appAssetLibraryPlacementOrderingRequests'):
            for position, entry in enumerate(relationships['orderedPlacements']['data']):
                self.placements[entry['id']]['position'] = position
            return 'ordering', 201, {'data': {'type': 'appAssetLibraryPlacementOrderingRequests', 'id': 'order'}}
        return 'unknown', 404, {'errors': [{'code': 'NOT_FOUND', 'detail': f'{method} {path}'}]}


def run_script(arguments, home, extra_env=None):
    env = {'PATH': os.environ.get('PATH', os.defpath), 'HOME': home, 'TMPDIR': home, 'no_proxy': '*'}
    env.update(extra_env or {})
    return subprocess.run([sys.executable, '-I', SCRIPT, *arguments], env=env, capture_output=True, text=True,
                          timeout=120)


class Fixture(unittest.TestCase):
    def setUp(self):
        self.tree = Tree()
        self.addCleanup(self.tree.remove)
        self.home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.home)

    def run_listing(self, *arguments, env=None):
        return run_script(['--root', self.tree.root, *arguments], self.home, env)


class ArgumentTest(Fixture):
    def test_the_key_is_required_without_dry_run(self):
        result = self.run_listing('--key-id', KEY_ID)
        self.assertEqual(result.returncode, 2)
        self.assertIn('--issuer-id, --key-file are required', result.stderr)

    def test_ids_are_checked(self):
        for arguments, text in ((('--key-id', 'abc', '--issuer-id', ISSUER), '--key-id'),
                                (('--key-id', KEY_ID, '--issuer-id', 'issuer'), '--issuer-id')):
            with self.subTest(text=text):
                result = self.run_listing(*arguments, '--key-file', 'key.p8')
                self.assertEqual(result.returncode, 2)
                self.assertIn(f'{text} is not an App Store Connect', result.stderr)

    def test_plain_http_only_to_this_machine(self):
        result = self.run_listing('--dry-run', '--api-root', 'http://example.com')
        self.assertEqual(result.returncode, 2)
        self.assertIn('must be https, or http to this machine', result.stderr)


class DryRunTest(Fixture):
    def test_checks_the_listing_first(self):
        self.tree.write('fastlane/metadata/en-US/keywords.txt', 'x' * 101 + '\n')
        result = self.run_listing('--dry-run')
        self.assertEqual(result.returncode, 1)
        self.assertIn('error: the store metadata check failed', result.stderr)

    def test_reads_no_credential_and_sends_nothing(self):
        self.tree.screenshots()
        result = self.run_listing('--dry-run', '--key-file', '/nonexistent/AuthKey.p8')
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertTrue(all(line.startswith('Would ') for line in lines), lines)
        self.assertIn('Would compare the en-US screenshots, by placement group from the reference data: 1 of '
                      '1206x2622, 1 of 1320x2868, 1 of 2064x2752', lines)
        self.assertEqual(lines[-1], 'Would send only what differs; nothing sent (dry run)')

    def test_the_repository_s_listing(self):
        result = run_script(['--dry-run'], self.home)
        self.assertEqual(result.returncode, 0, result.stderr)


@unittest.skipUnless(OPENSSL, 'openssl is missing')
class UploadTest(Fixture):
    @classmethod
    def setUpClass(cls):
        cls.keys = tempfile.mkdtemp()
        cls.private_key, cls.public_key = generate_key(cls.keys)
        cls.key_file = os.path.join(cls.keys, 'AuthKey.p8')
        with open(cls.key_file, 'w', encoding='ascii') as f:
            f.write(cls.private_key)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.keys)

    def setUp(self):
        super().setUp()
        self.fake = FakeAppStore(self.public_key)
        self.addCleanup(self.fake.close)
        self.tree.screenshots()

    def upload(self, env=None):
        result = self.run_listing('--api-root', self.fake.root, '--key-id', KEY_ID, '--issuer-id', ISSUER,
                                  '--key-file', self.key_file, '--poll-seconds', '0.01', env=env)
        self.assertEqual(self.fake.token_problems, [])
        return result

    def uploaded(self):
        result = self.upload()
        self.assertEqual(result.returncode, 0, result.stderr)
        return result

    def language(self, locale, part='version'):
        if part == 'version':
            return self.fake.version_languages[self.fake.version['id']][locale]['attributes']
        return self.fake.info_languages[self.fake.infos[0]['id']][locale]['attributes']

    def test_the_first_run_sends_everything(self):
        self.uploaded()
        for locale in LOCALES:
            self.assertEqual(self.language(locale)['keywords'], 'kanban,offline,reminders')
            self.assertEqual(self.language(locale)['supportUrl'], 'https://vikunja.io/help/mobile')
            self.assertNotIn('whatsNew', self.language(locale))
            self.assertEqual(self.language(locale, 'info')['subtitle'], 'Tasks on your own server')
            for group, name in SCREENSHOT_FILES.items():
                with open(os.path.join(self.tree.root, 'fastlane/screenshots', locale, name), 'rb') as f:
                    data = f.read()
                self.assertEqual(self.fake.screenshots(locale, group), [file_name(data)])
        self.assertEqual(self.language('de-DE', 'info')['name'], 'Vikunja: Aufgaben & Projekte')
        self.assertEqual(self.fake.version['attributes']['copyright'], '2026 Vikunja and contributors')
        # Both languages show the same three images, which go up once each,
        # all before the first wait for processing.
        self.assertEqual(self.fake.kinds().count('image-reserve'), 3)
        kinds = self.fake.kinds()
        self.assertLess(max(i for i, kind in enumerate(kinds) if kind == 'image-commit'), kinds.index('image-get'))
        self.assertEqual(self.fake.kinds().count('upload'), 3)
        self.assertEqual(self.fake.kinds().count('placement-create'), 6)
        self.assertEqual(self.fake.kinds().count('ordering'), 6)

    def test_a_second_run_sends_nothing(self):
        self.uploaded()
        self.fake.requests.clear()
        result = self.uploaded()
        self.assertEqual(self.fake.writes(), [])
        self.assertNotIn('images', self.fake.kinds())
        self.assertIn('Version 1.0 (PREPARE_FOR_SUBMISSION)', result.stdout)

    def test_a_changed_text_sends_only_that_field(self):
        self.uploaded()
        self.fake.requests.clear()
        self.tree.write('fastlane/metadata/de-DE/keywords.txt', 'kanban,offline,erinnerungen\n')
        result = self.uploaded()
        self.assertEqual(self.fake.writes(), ['version-language-update'])
        self.assertIn('Version de-DE: keywords', result.stdout)
        self.assertEqual(self.language('de-DE')['keywords'], 'kanban,offline,erinnerungen')

    def test_whats_new_only_once_a_version_was_on_the_app_store(self):
        self.tree.write('fastlane/metadata/en-US/release_notes.txt', 'Fixes.\n')
        self.uploaded()
        self.assertNotIn('whatsNew', self.language('en-US'))
        self.fake.versions.insert(0, self.fake.resource('appStoreVersions', versionString='0.9',
                                                        appVersionState='READY_FOR_DISTRIBUTION', copyright=None))
        self.uploaded()
        self.assertEqual(self.language('en-US')['whatsNew'], 'Fixes.')

    def test_without_an_editable_version_only_the_promotional_text(self):
        self.uploaded()
        self.fake.version['attributes']['appVersionState'] = 'READY_FOR_DISTRIBUTION'
        self.fake.infos[0]['attributes']['state'] = 'READY_FOR_DISTRIBUTION'
        self.fake.requests.clear()
        self.tree.write('fastlane/metadata/en-US/promotional_text.txt', 'Now with widgets.\n')
        self.tree.write('fastlane/metadata/en-US/description.txt', 'Another description.\n')
        self.tree.write('fastlane/screenshots/en-US/01-x-1320x2868.png', png(1320, 2868, text=b'new'))
        result = self.uploaded()
        self.assertEqual(self.fake.writes(), ['version-language-update'])
        self.assertEqual(self.language('en-US')['promotionalText'], 'Now with widgets.')
        self.assertEqual(self.language('en-US')['description'], 'The app for your Vikunja server.')
        self.assertIn('only the promotional text', result.stdout)
        self.assertIn('the screenshots wait for the next version', result.stdout)

    def test_no_version_at_all(self):
        self.fake.versions.clear()
        result = self.upload()
        self.assertEqual(result.returncode, 1)
        self.assertIn('the app has no iOS version', result.stderr)
        self.assertEqual(self.fake.writes(), [])

    def test_the_first_version_in_review_only_warns(self):
        self.fake.version['attributes']['appVersionState'] = 'WAITING_FOR_REVIEW'
        result = self.uploaded()
        self.assertIn('warning: no iOS version can take the listing now (1.0 WAITING_FOR_REVIEW)', result.stdout)
        self.assertEqual(self.fake.writes(), [])

    def test_a_changed_screenshot_replaces_only_its_group(self):
        self.uploaded()
        self.fake.requests.clear()
        new = png(1320, 2868, text=b'new')
        self.tree.write('fastlane/screenshots/en-US/01-x-1320x2868.png', new)
        self.tree.write('fastlane/screenshots/en-US/02-y-1320x2868.png', png(1320, 2868, text=b'second'))
        self.uploaded()
        self.assertEqual(self.fake.writes(), ['image-reserve', 'upload', 'image-commit', 'image-reserve', 'upload',
                                              'image-commit', 'placement-delete', 'placement-create',
                                              'placement-create', 'ordering'])
        self.assertEqual(self.fake.screenshots('en-US', LARGE),
                         [file_name(new), file_name(png(1320, 2868, text=b'second'))])
        self.assertEqual(len(self.fake.screenshots('de-DE', LARGE)), 1)

    def test_a_reordered_group_reuses_its_images(self):
        self.tree.write('fastlane/screenshots/en-US/02-y-1320x2868.png', png(1320, 2868, text=b'second'))
        self.uploaded()
        before = self.fake.screenshots('en-US', LARGE)
        os.rename(os.path.join(self.tree.root, 'fastlane/screenshots/en-US/02-y-1320x2868.png'),
                  os.path.join(self.tree.root, 'fastlane/screenshots/en-US/00-y-1320x2868.png'))
        self.fake.requests.clear()
        self.uploaded()
        self.assertNotIn('image-reserve', self.fake.kinds())
        self.assertEqual(self.fake.screenshots('en-US', LARGE), list(reversed(before)))

    def test_a_failed_processing_stops_the_run(self):
        self.fake.failing = True
        result = self.upload()
        self.assertEqual(result.returncode, 1)
        self.assertIn('App Store Connect did not take the image (FAILED', result.stderr)
        self.assertNotIn('placement-create', self.fake.kinds())

    def test_a_size_of_no_group_is_refused_before_any_screenshot_goes_up(self):
        self.tree.write('fastlane/screenshots/en-US/01-x-1290x2796.png', png(1290, 2796))
        result = self.upload()
        self.assertEqual(result.returncode, 1)
        self.assertIn('1290x2796 fits 0 screenshot groups of App Store Connect (none), not exactly one', result.stderr)
        self.assertEqual(self.fake.writes(), [])

    def test_every_page_is_read(self):
        self.fake.page_size = 1
        self.fake.versions.insert(0, self.fake.resource('appStoreVersions', versionString='0.9',
                                                        appVersionState='READY_FOR_DISTRIBUTION', copyright=None))
        self.uploaded()
        self.fake.requests.clear()
        self.uploaded()
        self.assertEqual(self.fake.writes(), [])

    def test_a_next_page_on_another_host_is_refused(self):
        self.fake.page_size = 1
        self.fake.versions.append(self.fake.resource('appStoreVersions', versionString='0.9',
                                                     appVersionState='READY_FOR_DISTRIBUTION', copyright=None))
        self.fake.link_root = 'http://127.0.0.2:1'
        result = self.upload()
        self.assertEqual(result.returncode, 1)
        self.assertIn('outside', result.stderr)
        self.assertEqual(self.fake.writes(), [])

    def test_languages_beyond_the_repository_stay(self):
        version_id = self.fake.version['id']
        french = self.fake.resource('appStoreVersionLocalizations', locale='fr-FR', description='Une app.')
        self.fake.version_languages[version_id] = {'fr-FR': french}
        self.uploaded()
        self.assertEqual(self.fake.version_languages[version_id]['fr-FR']['attributes']['description'], 'Une app.')

    def test_the_token_is_masked_first_on_github_actions(self):
        result = self.upload(env={'GITHUB_ACTIONS': 'true'})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(result.stdout.startswith('::add-mask::'))
        token = result.stdout.splitlines()[0][len('::add-mask::'):]
        self.assertNotIn(token, '\n'.join(result.stdout.splitlines()[1:]) + result.stderr)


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
        """PATH with a python3 first that logs whether it was started with a key secret in its environment."""
        shims = os.path.join(self.tmp, 'shims')
        os.makedirs(shims, exist_ok=True)
        self.shim_log = os.path.join(self.tmp, 'python3.log')
        shim = os.path.join(shims, 'python3')
        with open(shim, 'w', encoding='utf-8') as handle:
            handle.write(f'#!{sys.executable}\nimport os, sys\n'
                         f'with open({self.shim_log!r}, "a") as log:\n'
                         f'    log.write(str(any(name in os.environ for name in {SECRETS!r})) + "\\n")\n'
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
        for arguments in ((), ('sync',), ('--dry-run',), ('scope', '--dry-run'), ('upload', 'scope')):
            with self.subTest(arguments=arguments):
                result = self.wrapper(*arguments)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stderr, 'usage: tool/ci/asc_listing.sh scope|upload [--dry-run]\n')

    def test_scope(self):
        result = self.wrapper('scope', OUTSIDE_STORE_LISTING_ENVIRONMENT='false')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout,
                         'The App Store listing key is not readable outside the environment store-listing.\n')
        result = self.wrapper('scope', OUTSIDE_STORE_LISTING_ENVIRONMENT='true', **OFFICIAL)
        self.assertEqual(result.returncode, 1)
        self.assertTrue(result.stdout.startswith('::error title=App Store listing key outside its environment::'
                                                 'go-vikunja/app can read VIKUNJA_APP_ASC_LISTING_KEY_P8'))
        for value in (None, '', 'True'):
            with self.subTest(value=value):
                env = {} if value is None else {'OUTSIDE_STORE_LISTING_ENVIRONMENT': value}
                result = self.wrapper('scope', **env)
                self.assertEqual(result.returncode, 1)
                self.assertIn('not true or false', result.stderr)

    def test_uploads_only_on_main_of_the_official_repository(self):
        for change in ({'GITHUB_REPOSITORY': 'someone/app'}, {'GITHUB_REPOSITORY_ID': '1'},
                       {'GITHUB_REF': 'refs/heads/feature'}, {'GITHUB_ACTIONS': 'false'}):
            with self.subTest(change=change):
                result = self.wrapper('upload', **{**OFFICIAL, **dict.fromkeys(SECRETS, 'x'), **change})
                self.assertEqual(result.returncode, 1)
                self.assertIn('error: only a run on main of go-vikunja/app (id 1468952826) on GitHub Actions uploads '
                              'the listing', ' '.join(result.stderr.split()))

    def test_the_dry_run_runs_anywhere_and_python_never_sees_the_key(self):
        result = self.wrapper('upload', '--dry-run', PATH=self.python_shim(), **dict.fromkeys(SECRETS, 'x'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(all(line.startswith('Would ') for line in result.stdout.splitlines()))
        self.assert_python_never_saw_the_key()

    def test_an_official_run_names_the_missing_secrets(self):
        result = self.wrapper('upload', **OFFICIAL, VIKUNJA_APP_ASC_LISTING_KEY_ID=KEY_ID)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(' '.join(result.stderr.split()),
                         'error: VIKUNJA_APP_ASC_LISTING_ISSUER_ID VIKUNJA_APP_ASC_LISTING_KEY_P8 empty: they are '
                         'secrets of the environment store-listing (docs/releasing.md)')


@unittest.skipUnless(OPENSSL, 'openssl is missing')
class WrapperUploadTest(WrapperFixture):
    def test_an_official_run_uploads_the_repository_s_listing(self):
        keys = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, keys)
        private_key, public_key = generate_key(keys)
        fake = FakeAppStore(public_key)
        self.addCleanup(fake.close)
        result = self.wrapper('upload', **OFFICIAL, PATH=self.python_shim(), VIKUNJA_APP_ASC_API_ROOT=fake.root,
                              VIKUNJA_APP_ASC_LISTING_KEY_ID=KEY_ID, VIKUNJA_APP_ASC_LISTING_ISSUER_ID=ISSUER,
                              VIKUNJA_APP_ASC_LISTING_KEY_P8=private_key)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_python_never_saw_the_key()
        self.assertEqual(fake.token_problems, [])
        self.assertIn('version-language-create', fake.kinds())
        output = result.stdout + result.stderr
        for line in private_key.splitlines():
            if line and not line.startswith('-----'):
                self.assertNotIn(line, output)


if __name__ == '__main__':
    unittest.main()
