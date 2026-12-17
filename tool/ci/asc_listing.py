#!/usr/bin/env python3
"""Uploads the App Store listing to App Store Connect (decision log: Releases).

  python3 -I tool/ci/asc_listing.py [--root DIR] [--bundle-id ID] [--api-root URL]
      [--key-id ID --issuer-id ID --key-file F] [--dry-run]

For each listing language of tool/check_store_metadata.py (en-US, de-DE),
from fastlane/metadata/<language>/: the app information's name, subtitle and
privacy policy URL, and the App Store version's description, keywords,
promotional text, support and marketing URLs and, once a version has been on
the App Store, What's new; the version's copyright from
fastlane/metadata/copyright.txt; and the screenshots of
fastlane/screenshots/<language>/ in file-name order, each size in the
placement group that App Store Connect's reference data names for it (the App
Asset Library). Only what differs is sent. Everything goes to the version
that can still be edited (Prepare for Submission or rejected); without one,
only the promotional text goes to the version on the App Store, and while
the first version is in review nothing goes up. Languages,
screenshot sizes and fields that the repository does not have stay as they
are, and so do library images that no placement uses any more.
The store metadata check runs before any request, with --dry-run too.
Standard library only: openssl signs the token with the key, which it gets
through stdin, and the token is masked on GitHub Actions. --dry-run prints
what it would read and send and reads no credential. Exit 0 when done or
nothing differs, 1 on an error, 2 on a usage error.
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.append(os.path.dirname(os.path.abspath(__file__)))
sys.path.append(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import check_store_metadata  # noqa: E402
from play_upload import OPENER, b64url, https_or_local  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_API_ROOT = 'https://api.appstoreconnect.apple.com'
BUNDLE_ID = 'io.vikunja.app'
LOCALES = tuple(check_store_metadata.LOCALES)
INFO_FIELDS = {'name.txt': 'name', 'subtitle.txt': 'subtitle', 'privacy_url.txt': 'privacyPolicyUrl'}
VERSION_FIELDS = {'description.txt': 'description', 'keywords.txt': 'keywords',
                  'promotional_text.txt': 'promotionalText', 'support_url.txt': 'supportUrl',
                  'marketing_url.txt': 'marketingUrl', 'release_notes.txt': 'whatsNew'}
EDITABLE = {'PREPARE_FOR_SUBMISSION', 'DEVELOPER_REJECTED', 'REJECTED', 'METADATA_REJECTED', 'INVALID_BINARY'}
ON_STORE = {'READY_FOR_DISTRIBUTION', 'REPLACED_WITH_NEW_VERSION'}
LIVE = 'READY_FOR_DISTRIBUTION'
SCREENSHOT = 'APP_SCREENSHOT'
CATEGORY = 'APP_SCREENSHOTS_AND_PREVIEWS'
PLATFORMS = {'IPHONE_APP_STORE', 'IPAD_APP_STORE'}
PROCESSED = {'COMPLETE', 'PREPARE_FOR_SUBMISSION', 'READY_FOR_REVIEW', 'WAITING_FOR_REVIEW', 'IN_REVIEW',
             'ACCEPTED', 'APPROVED'}
PROCESSING = {'AWAITING_UPLOAD', 'UPLOAD_COMPLETE'}
AUDIENCE = 'appstoreconnect-v1'
# Apple refuses tokens that live longer than 20 minutes; one less for clock skew.
TOKEN_LIFETIME = 1140
TOKEN_RENEWAL = 600
TIMEOUT = 60
UPLOAD_TIMEOUT = 300
PROCESSING_TIMEOUT = 900
SIGNING_FAILED = 'openssl could not sign with the App Store Connect API key'
KEY_ID = re.compile(r'[A-Z0-9]{8,20}')
ISSUER_ID = re.compile(r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')
DOCS = 'docs/releasing.md, section The workflow "Store listing"'


class AscError(Exception):
    pass


def parse_arguments(argv):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--root', default=ROOT)
    parser.add_argument('--bundle-id', default=BUNDLE_ID)
    parser.add_argument('--api-root', default=DEFAULT_API_ROOT)
    parser.add_argument('--key-id')
    parser.add_argument('--issuer-id')
    parser.add_argument('--key-file')
    parser.add_argument('--dry-run', action='store_true')
    parser.add_argument('--poll-seconds', type=float, default=5.0, help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    if not https_or_local(args.api_root):
        parser.error(f'--api-root {args.api_root} must be https, or http to this machine')
    args.api_root = args.api_root.rstrip('/')
    if not args.dry_run:
        missing = [name for name in ('key_id', 'issuer_id', 'key_file') if not getattr(args, name)]
        if missing:
            parser.error('without --dry-run, ' + ', '.join('--' + name.replace('_', '-') for name in missing)
                         + ' are required')
        if not KEY_ID.fullmatch(args.key_id):
            parser.error('--key-id is not an App Store Connect key id')
        if not ISSUER_ID.fullmatch(args.issuer_id):
            parser.error('--issuer-id is not an App Store Connect issuer id')
    return args


class Screenshot:
    def __init__(self, path, width, height, data):
        self.path = path
        self.name = os.path.basename(path)
        self.width = width
        self.height = height
        self.data = data
        self.extension = os.path.splitext(path)[1].lower()
        # The library keeps the file name, so it identifies the image on the
        # next run: the same bytes are never uploaded twice.
        self.file_name = hashlib.sha256(data).hexdigest()[:32] + self.extension


def read_listing(root):
    """{'locales': {locale: {'info': {...}, 'version': {...}, 'screenshots': [Screenshot]}}, 'copyright': str}."""
    errors = check_store_metadata.Checker(root, False).run()
    if errors:
        raise AscError('the store metadata check failed:\n  ' + '\n  '.join(errors))
    metadata = os.path.join(root, 'fastlane', 'metadata')
    listing = {'locales': {}, 'copyright': check_store_metadata.read_value(os.path.join(metadata, 'copyright.txt'))}
    for locale in LOCALES:
        directory = os.path.join(metadata, locale)
        entry = {'info': {}, 'version': {}, 'screenshots': []}
        for fields, part in ((INFO_FIELDS, 'info'), (VERSION_FIELDS, 'version')):
            for name, attribute in fields.items():
                path = os.path.join(directory, name)
                if os.path.isfile(path):
                    value = check_store_metadata.read_value(path)
                    if value:
                        entry[part][attribute] = value
        shots = os.path.join(root, 'fastlane', 'screenshots', locale)
        if os.path.isdir(shots):
            for name in sorted(os.listdir(shots)):
                if name.startswith('.'):
                    continue
                path = os.path.join(shots, name)
                width, height, _ = check_store_metadata.png_or_jpeg_size(path)
                with open(path, 'rb') as f:
                    entry['screenshots'].append(Screenshot(path, width, height, f.read()))
        listing['locales'][locale] = entry
    return listing


def der_to_raw(der):
    """ECDSA signature from openssl's DER SEQUENCE of r and s to JWS's 64 bytes."""
    def integer(offset):
        if der[offset] != 0x02:
            raise AscError(SIGNING_FAILED)
        length = der[offset + 1]
        value = der[offset + 2:offset + 2 + length].lstrip(b'\x00')
        if len(value) > 32:
            raise AscError(SIGNING_FAILED)
        return value.rjust(32, b'\x00'), offset + 2 + length

    if len(der) < 8 or der[0] != 0x30:
        raise AscError(SIGNING_FAILED)
    start = 3 if der[1] == 0x81 else 2
    r, offset = integer(start)
    s, _ = integer(offset)
    return r + s


def signed_token(key_id, issuer_id, key_pem, now):
    header = b64url(json.dumps({'alg': 'ES256', 'kid': key_id, 'typ': 'JWT'}, separators=(',', ':')).encode())
    claims = b64url(json.dumps({'iss': issuer_id, 'iat': now, 'exp': now + TOKEN_LIFETIME, 'aud': AUDIENCE},
                               separators=(',', ':')).encode())
    with tempfile.TemporaryDirectory() as directory:
        path = os.path.join(directory, 'jwt-signing-input')
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'wb') as f:
            f.write(f'{header}.{claims}'.encode('ascii'))
        try:
            # openssl's messages can quote the key, so they are never shown.
            result = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', '/dev/stdin', path],
                                    input=key_pem.encode('utf-8'), capture_output=True, check=False,
                                    timeout=TIMEOUT)
        except (OSError, subprocess.SubprocessError):
            raise AscError(SIGNING_FAILED) from None
    if result.returncode != 0 or not result.stdout:
        raise AscError(SIGNING_FAILED)
    return f'{header}.{claims}.{b64url(der_to_raw(result.stdout))}'


def error_message(error):
    try:
        payload = json.loads(error.read())
    except (OSError, ValueError):
        return ''
    finally:
        error.close()
    entries = payload.get('errors') if isinstance(payload, dict) else None
    if not isinstance(entries, list):
        return ''
    parts = []
    for entry in entries:
        if isinstance(entry, dict):
            text = ': '.join(str(entry[key]) for key in ('code', 'detail') if isinstance(entry.get(key), str))
            parts.append(text or str(entry.get('title', '')))
    return ' '.join('; '.join(parts).split())[:500]


class Client:
    def __init__(self, api_root, key_id, issuer_id, key_pem):
        self.api_root = api_root
        self.key_id = key_id
        self.issuer_id = issuer_id
        self.key_pem = key_pem
        self.token = None
        self.issued = 0

    def bearer(self):
        now = int(time.time())
        if self.token is None or now - self.issued >= TOKEN_RENEWAL:
            self.token = signed_token(self.key_id, self.issuer_id, self.key_pem, now)
            self.issued = now
            if os.environ.get('GITHUB_ACTIONS') == 'true':
                print(f'::add-mask::{self.token}', flush=True)
        return self.token

    def url(self, path, query=None):
        url = path if path.startswith(self.api_root + '/') else self.api_root + path
        if query:
            url += '?' + urllib.parse.urlencode(query, safe='[],')
        return url

    def send(self, method, path, what, *, query=None, body=None):
        url = self.url(path, query)
        if not url.startswith(self.api_root + '/'):
            raise AscError(f'{what}: App Store Connect pointed to {url}, outside {self.api_root}')
        headers = {'Accept': 'application/json', 'Authorization': f'Bearer {self.bearer()}'}
        data = None
        if body is not None:
            data = json.dumps(body).encode('utf-8')
            headers['Content-Type'] = 'application/json'
        request = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with OPENER.open(request, timeout=TIMEOUT) as response:
                raw = response.read()
        except urllib.error.HTTPError as error:
            message = error_message(error)
            raise AscError(f'{what} answered HTTP {error.code}' + (f': {message}' if message else '')) from None
        except OSError as error:
            raise AscError(f'{what} failed: {getattr(error, "reason", None) or error}') from None
        if not raw.strip():
            return {}
        try:
            answer = json.loads(raw)
        except ValueError:
            raise AscError(f'{what} did not answer JSON') from None
        if not isinstance(answer, dict):
            raise AscError(f'{what} did not answer a JSON object')
        return answer

    def get_all(self, path, what, query=None):
        """(data, included) of every page of a collection."""
        data, included = [], []
        answer = self.send('GET', path, what, query=query)
        while True:
            page = answer.get('data')
            if not isinstance(page, list):
                raise AscError(f'{what} answered no list')
            data += page
            included += answer.get('included') or []
            following = (answer.get('links') or {}).get('next')
            if not following:
                return data, included
            answer = self.send('GET', following, what)

    def get_one(self, path, what, query=None):
        answer = self.send('GET', path, what, query=query)
        if not isinstance(answer.get('data'), dict):
            raise AscError(f'{what} answered no resource')
        return answer['data']


def attributes(resource):
    found = resource.get('attributes')
    return found if isinstance(found, dict) else {}


def related_id(resource, name):
    related = ((resource.get('relationships') or {}).get(name) or {}).get('data')
    return related.get('id') if isinstance(related, dict) else None


def find_app(client, bundle_id):
    apps, _ = client.get_all('/v1/apps', 'the app lookup',
                             {'filter[bundleId]': bundle_id, 'fields[apps]': 'bundleId,primaryLocale'})
    apps = [app for app in apps if attributes(app).get('bundleId') == bundle_id]
    if len(apps) != 1:
        raise AscError(f'App Store Connect has {len(apps)} apps with the bundle id {bundle_id}; the key sees '
                       'only the apps of its team')
    app = apps[0]
    if attributes(app).get('primaryLocale') != 'en-US':
        print(f'warning: the app\'s primary language is {attributes(app).get("primaryLocale")}, not en-US '
              f'({DOCS})')
    return app['id']


def choose_version(client, app_id):
    """(version or None while none can take the listing, editable, what's new allowed)."""
    versions, _ = client.get_all(f'/v1/apps/{app_id}/appStoreVersions', 'the versions',
                                 {'filter[platform]': 'IOS', 'limit': 200,
                                  'fields[appStoreVersions]': 'versionString,appVersionState,copyright'})
    editable = [version for version in versions if attributes(version).get('appVersionState') in EDITABLE]
    if len(editable) > 1:
        names = ', '.join(str(attributes(version).get('versionString')) for version in editable)
        raise AscError(f'more than one iOS version can be edited ({names})')
    on_store = any(attributes(version).get('appVersionState') in ON_STORE for version in versions)
    if editable:
        return editable[0], True, on_store
    live = [version for version in versions if attributes(version).get('appVersionState') == LIVE]
    if len(live) > 1:
        raise AscError(f'{len(live)} iOS versions are on the App Store')
    if live:
        return live[0], False, on_store
    if not versions:
        raise AscError(f'the app has no iOS version. Create one in App Store Connect ({DOCS})')
    # The first version in review: nothing can be edited until it is released or rejected.
    states = ', '.join(f'{attributes(version).get("versionString")} {attributes(version).get("appVersionState")}'
                       for version in versions)
    print(f'warning: no iOS version can take the listing now ({states}); run the workflow again once a version '
          'can be edited or is on the App Store')
    return None, False, on_store


def sync_localizations(client, existing, wanted, create, update, label):
    """PATCHes what differs, POSTs a language that is missing; returns the changed languages."""
    by_locale = {attributes(entry).get('locale'): entry for entry in existing}
    changed = {}
    for locale, values in wanted.items():
        current = by_locale.get(locale)
        if current is None:
            if values:
                created = create(locale, values)
                by_locale[locale] = created
                changed[locale] = sorted(values)
            continue
        differs = {key: value for key, value in values.items() if attributes(current).get(key) != value}
        if differs:
            update(current['id'], differs)
            changed[locale] = sorted(differs)
    for locale, fields in changed.items():
        print(f'{label} {locale}: {", ".join(fields)}')
    return by_locale


def sync_version(client, version, listing, full, whats_new):
    version_id = version['id']
    existing, _ = client.get_all(f'/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations',
                                 'the version\'s languages', {'limit': 200})
    wanted = {}
    for locale, entry in listing['locales'].items():
        values = dict(entry['version'])
        if not whats_new:
            values.pop('whatsNew', None)
        if not full:
            values = {key: value for key, value in values.items() if key == 'promotionalText'}
        wanted[locale] = values
    if not full:
        present = {attributes(entry).get('locale') for entry in existing}
        for locale in [locale for locale in wanted if locale not in present]:
            print(f'warning: the version on the App Store has no {locale}; its promotional text waits for the next '
                  'version')
            del wanted[locale]

    def create(locale, values):
        body = {'data': {'type': 'appStoreVersionLocalizations', 'attributes': {'locale': locale, **values},
                         'relationships': {'appStoreVersion': {'data': {'type': 'appStoreVersions',
                                                                        'id': version_id}}}}}
        return client.send('POST', '/v1/appStoreVersionLocalizations', f'creating the version\'s {locale}',
                           body=body)['data']

    def update(localization_id, values):
        body = {'data': {'type': 'appStoreVersionLocalizations', 'id': localization_id, 'attributes': values}}
        client.send('PATCH', f'/v1/appStoreVersionLocalizations/{localization_id}', 'updating a version language',
                    body=body)

    by_locale = sync_localizations(client, existing, wanted, create, update, 'Version')
    if full and attributes(version).get('copyright') != listing['copyright']:
        body = {'data': {'type': 'appStoreVersions', 'id': version_id,
                         'attributes': {'copyright': listing['copyright']}}}
        client.send('PATCH', f'/v1/appStoreVersions/{version_id}', 'updating the copyright', body=body)
        print('Version: copyright')
    return by_locale


def sync_app_info(client, app_id, listing):
    infos, _ = client.get_all(f'/v1/apps/{app_id}/appInfos', 'the app information', {'fields[appInfos]': 'state'})
    editable = [info for info in infos if attributes(info).get('state') in EDITABLE]
    if not editable:
        print('warning: no app information can be edited now; the name, subtitle and privacy policy URL wait for '
              'the next version')
        return
    if len(editable) > 1:
        raise AscError(f'{len(editable)} app informations can be edited')
    info_id = editable[0]['id']
    existing, _ = client.get_all(f'/v1/appInfos/{info_id}/appInfoLocalizations', 'the app information\'s languages',
                                 {'limit': 200})
    wanted = {locale: dict(entry['info']) for locale, entry in listing['locales'].items()}

    def create(locale, values):
        body = {'data': {'type': 'appInfoLocalizations', 'attributes': {'locale': locale, **values},
                         'relationships': {'appInfo': {'data': {'type': 'appInfos', 'id': info_id}}}}}
        return client.send('POST', '/v1/appInfoLocalizations', f'creating the app information\'s {locale}',
                           body=body)['data']

    def update(localization_id, values):
        body = {'data': {'type': 'appInfoLocalizations', 'id': localization_id, 'attributes': values}}
        client.send('PATCH', f'/v1/appInfoLocalizations/{localization_id}', 'updating an app information language',
                    body=body)

    sync_localizations(client, existing, wanted, create, update, 'App information')


class Catalog:
    """The placement groups of App Store version screenshots, from App Store
    Connect's reference data rather than a table, as Apple adds groups."""

    def __init__(self, reference):
        features = {feature.get('featureId'): feature for feature in reference.get('features') or []}
        policies = (features.get('APP_STORE_VERSIONS') or {}).get('placementPolicies') or []
        self.limits = {}
        for policy in policies:
            if policy.get('placementType') == SCREENSHOT:
                for limit in policy.get('groupLimits') or []:
                    for group in limit.get('groupIds') or []:
                        self.limits[group] = limit.get('maxCount')
        platforms = {group.get('placementProfileGroupId'): group.get('platform')
                     for group in reference.get('placementProfileGroups') or []}
        types = {kind.get('placementTypeId'): kind for kind in reference.get('placementTypes') or []}
        mappings = (types.get(SCREENSHOT) or {}).get('specMappings') or []
        self.specs = {spec.get('specId'): spec for spec in reference.get('imageSpecs') or []}
        self.group_specs = {mapping.get('placementGroupId'): set(mapping.get('specs') or []) for mapping in mappings
                            if mapping.get('placementGroupId') in self.limits
                            and platforms.get(mapping.get('placementGroupId')) in PLATFORMS}
        if not self.group_specs:
            raise AscError('App Store Connect\'s reference data names no iPhone or iPad screenshot group for App '
                           'Store versions')

    def group(self, shot):
        def fits(spec_id):
            dimensions = (self.specs.get(spec_id) or {}).get('dimensions') or {}
            for width, height in ((shot.width, shot.height), (shot.height, shot.width)):
                if (dimensions.get('minWidth', -1) <= width <= dimensions.get('maxWidth', -1)
                        and dimensions.get('minHeight', -1) <= height <= dimensions.get('maxHeight', -1)):
                    return True
            return False

        groups = sorted(group for group, specs in self.group_specs.items() if any(fits(spec) for spec in specs))
        if len(groups) != 1:
            found = ', '.join(groups) if groups else 'none'
            raise AscError(f'{shot.path}: {shot.width}x{shot.height} fits {len(groups)} screenshot groups of App '
                           f'Store Connect ({found}), not exactly one')
        return groups[0]


def screenshot_plan(catalog, listing):
    """{locale: {group: [Screenshot]}} in file-name order, checked against the group limits."""
    plan = {}
    for locale, entry in listing['locales'].items():
        groups = {}
        for shot in entry['screenshots']:
            groups.setdefault(catalog.group(shot), []).append(shot)
        for group, shots in groups.items():
            limit = catalog.limits.get(group)
            if isinstance(limit, int) and len(shots) > limit:
                raise AscError(f'fastlane/screenshots/{locale}: {len(shots)} screenshots for {group}, App Store '
                               f'Connect takes {limit}')
        if groups:
            plan[locale] = groups
    return plan


def library_images(client, library_id):
    images, _ = client.get_all(f'/v1/appAssetLibraries/{library_id}/images', 'the asset library',
                               {'filter[category]': CATEGORY, 'limit': 200,
                                'fields[appAssetLibraryImages]': 'fileName,state,specId'})
    usable = {}
    for image in images:
        state = attributes(image).get('state')
        name = attributes(image).get('fileName')
        # An abandoned reservation (AWAITING_UPLOAD) never finishes processing.
        if name and (state in PROCESSED or (state == 'UPLOAD_COMPLETE' and name not in usable)):
            usable[name] = image
    return usable


def upload_parts(shot, operations):
    for operation in operations:
        url = operation.get('url', '')
        if not https_or_local(url):
            raise AscError(f'{shot.path}: App Store Connect gave an upload URL that is not https')
        offset, length = int(operation.get('offset', 0)), int(operation.get('length', len(shot.data)))
        headers = {header['name']: header['value'] for header in operation.get('requestHeaders') or []
                   if isinstance(header, dict) and 'name' in header and 'value' in header}
        request = urllib.request.Request(url, data=shot.data[offset:offset + length], headers=headers,
                                         method=operation.get('method', 'PUT'))
        try:
            with OPENER.open(request, timeout=UPLOAD_TIMEOUT) as response:
                response.read()
        except urllib.error.HTTPError as error:
            error.close()
            raise AscError(f'{shot.path}: the upload answered HTTP {error.code}') from None
        except OSError as error:
            raise AscError(f'{shot.path}: the upload failed: {getattr(error, "reason", None) or error}') from None


def upload_image(client, library_id, shot, locale):
    body = {'data': {'type': 'appAssetLibraryImages',
                     'attributes': {'fileName': shot.file_name, 'fileSize': len(shot.data), 'category': CATEGORY,
                                    'referenceName': f'{locale} {shot.name}'},
                     'relationships': {'assetLibrary': {'data': {'type': 'appAssetLibraries', 'id': library_id}}}}}
    image = client.send('POST', '/v1/appAssetLibraryImages', f'reserving {shot.path}', body=body)['data']
    upload_parts(shot, attributes(image).get('uploadOperations') or [])
    client.send('PATCH', f'/v1/appAssetLibraryImages/{image["id"]}', f'committing {shot.path}',
                body={'data': {'type': 'appAssetLibraryImages', 'id': image['id'], 'attributes': {'uploaded': True}}})
    print(f'Uploaded {os.path.relpath(shot.path)} as {shot.file_name}')
    return image


def processed(client, image, shot, poll_seconds):
    deadline = time.monotonic() + PROCESSING_TIMEOUT
    while True:
        image = client.get_one(f'/v1/appAssetLibraryImages/{image["id"]}', f'the state of {shot.path}',
                               {'fields[appAssetLibraryImages]': 'fileName,state,stateDetails,specId'})
        state = attributes(image).get('state')
        if state in PROCESSED:
            return image
        if state not in PROCESSING:
            details = json.dumps(attributes(image).get('stateDetails'))[:300]
            raise AscError(f'{shot.path}: App Store Connect did not take the image ({state}: {details})')
        if time.monotonic() > deadline:
            raise AscError(f'{shot.path}: still {state} after {PROCESSING_TIMEOUT // 60} minutes')
        time.sleep(poll_seconds)


def check_spec(image, shot, group, catalog):
    spec = attributes(image).get('specId')
    if spec not in catalog.group_specs[group]:
        raise AscError(f'{shot.path}: App Store Connect matched it to the specification {spec}, which {group} does '
                       'not take')


def placement_body(image, group, localization):
    return {'data': {'type': 'appAssetLibraryPlacements',
                     'attributes': {'placementType': SCREENSHOT, 'placementGroup': group},
                     'relationships': {
                         'image': {'data': {'type': 'appAssetLibraryImages', 'id': image['id']}},
                         'appStoreVersionLocalization': {'data': {'type': 'appStoreVersionLocalizations',
                                                                  'id': localization['id']}}}}}


def ordering_body(created, group, localization):
    return {'data': {'type': 'appAssetLibraryPlacementOrderingRequests',
                     'attributes': {'placementGroup': group},
                     'relationships': {
                         'orderedPlacements': {'data': [{'type': 'appAssetLibraryPlacements', 'id': placement}
                                                        for placement in created]},
                         'appStoreVersionLocalization': {'data': {'type': 'appStoreVersionLocalizations',
                                                                  'id': localization['id']}}}}}


def sync_screenshots(client, app_id, by_locale, plan, catalog, poll_seconds):
    changes = []
    for locale, groups in plan.items():
        localization = by_locale.get(locale)
        if localization is None:
            raise AscError(f'the version has no {locale}, so its screenshots have nowhere to go')
        for group, shots in sorted(groups.items()):
            placements, included = client.get_all(
                f'/v1/appStoreVersionLocalizations/{localization["id"]}/placements',
                f'the {locale} {group} screenshots',
                {'filter[placementType]': SCREENSHOT, 'filter[placementGroup]': group, 'sort': 'placementGroupPosition',
                 'include': 'image', 'fields[appAssetLibraryImages]': 'fileName', 'limit': 50})
            names = {image['id']: attributes(image).get('fileName') for image in included
                     if image.get('type') == 'appAssetLibraryImages'}
            current = [names.get(related_id(placement, 'image')) for placement in placements]
            if current != [shot.file_name for shot in shots]:
                changes.append((locale, localization, group, shots, placements))
    if not changes:
        return
    library_id = client.get_one(f'/v1/apps/{app_id}/assetLibrary', 'the asset library')['id']
    library = library_images(client, library_id)
    # Every upload goes up before the first wait, so that Apple processes them side by side.
    for locale, _, _, shots, _ in changes:
        for shot in shots:
            if shot.file_name not in library:
                library[shot.file_name] = upload_image(client, library_id, shot, locale)
    ready = {}
    for _, _, group, shots, _ in changes:
        for shot in shots:
            if shot.file_name not in ready:
                ready[shot.file_name] = processed(client, library[shot.file_name], shot, poll_seconds)
            check_spec(ready[shot.file_name], shot, group, catalog)
    for locale, localization, group, shots, placements in changes:
        for placement in placements:
            client.send('DELETE', f'/v1/appAssetLibraryPlacements/{placement["id"]}',
                        f'removing an old {locale} {group} screenshot')
        created = [client.send('POST', '/v1/appAssetLibraryPlacements', f'placing a {locale} {group} screenshot',
                               body=placement_body(ready[shot.file_name], group, localization))['data']['id']
                   for shot in shots]
        client.send('POST', '/v1/appAssetLibraryPlacementOrderingRequests',
                    f'ordering the {locale} {group} screenshots', body=ordering_body(created, group, localization))
        print(f'Screenshots {locale} {group}: {len(shots)}')


def print_dry_run(args, listing):
    print(f'Would sign a token with the key --key-id for --issuer-id (ES256, {TOKEN_LIFETIME // 60} minutes)')
    print(f'Would find {args.bundle_id} at {args.api_root}, its iOS version that can be edited, else the one on the '
          'App Store (only the promotional text), and its app information')
    for locale, entry in listing['locales'].items():
        print(f'Would compare {locale}: app information {", ".join(sorted(entry["info"])) or "none"}; version '
              f'{", ".join(sorted(entry["version"])) or "none"} (whatsNew only once a version has been on the App '
              'Store)')
        if entry['screenshots']:
            sizes = {}
            for shot in entry['screenshots']:
                sizes[f'{shot.width}x{shot.height}'] = sizes.get(f'{shot.width}x{shot.height}', 0) + 1
            print(f'Would compare the {locale} screenshots, by placement group from the reference data: '
                  + ', '.join(f'{count} of {size}' for size, count in sorted(sizes.items())))
    print(f'Would compare the copyright "{listing["copyright"]}"')
    print('Would send only what differs; nothing sent (dry run)')


def run(args):
    listing = read_listing(args.root)
    if args.dry_run:
        print_dry_run(args, listing)
        return
    with open(args.key_file, encoding='utf-8') as f:
        key_pem = f.read()
    if '-----BEGIN PRIVATE KEY-----' not in key_pem:
        raise AscError('--key-file is not the content of an AuthKey_<id>.p8 file')
    client = Client(args.api_root, args.key_id, args.issuer_id, key_pem)
    app_id = find_app(client, args.bundle_id)
    version, full, whats_new = choose_version(client, app_id)
    if version is None:
        return
    name = attributes(version).get('versionString')
    print(f'Version {name} ({attributes(version).get("appVersionState")})'
          + ('' if full else ': only the promotional text, until the next version can be edited'))
    has_screenshots = any(entry['screenshots'] for entry in listing['locales'].values())
    plan = catalog = None
    if full and has_screenshots:
        # A screenshot that fits no group stops the run before anything is written.
        reference, _ = client.get_all('/v1/appAssetLibraryRefData', 'the screenshot specifications',
                                      {'fields[appAssetLibraryRefData]':
                                       'features,placementProfileGroups,imageSpecs,placementTypes'})
        if not reference:
            raise AscError('App Store Connect answered no screenshot specifications')
        catalog = Catalog(attributes(reference[0]))
        plan = screenshot_plan(catalog, listing)
    by_locale = sync_version(client, version, listing, full, whats_new)
    if not full:
        if has_screenshots:
            print('warning: the screenshots wait for the next version that can be edited')
        return
    sync_app_info(client, app_id, listing)
    if plan:
        sync_screenshots(client, app_id, by_locale, plan, catalog, args.poll_seconds)


def main(argv):
    args = parse_arguments(argv)
    try:
        run(args)
    except (AscError, OSError, check_store_metadata.MetadataError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    if not args.dry_run:
        print('Done: App Store Connect has what of the listing it can take now')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
