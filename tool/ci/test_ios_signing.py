import base64
import datetime
import hashlib
import os
import json
import plistlib
import shlex
import shutil
import ssl
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
import zlib

from ios_signing import (archive_errors, certificate_sha256, missing_entitlements, plist_differences, products_errors,
                         profile_errors, same_plist, signature_errors, signed_errors)

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, 'tool/ci/ios_signing.py')
RUNNER_ENTITLEMENTS = os.path.join(ROOT, 'app/ios/Runner/Runner.entitlements')
WIDGETS_ENTITLEMENTS = os.path.join(ROOT, 'app/ios/VikunjaWidgets/VikunjaWidgets.entitlements')
TEAM = 'AB12CD34EF'
UUID = '0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0'
CERTIFICATE = b'the DER bytes of the distribution certificate'
OTHER_CERTIFICATE = b'another certificate'
NOW = datetime.datetime(2026, 11, 30, 12, 0)
GROUPS = {'com.apple.security.application-groups': ['group.io.vikunja.app']}
DETAILS = f'''Executable=/work/ipa/Payload/Runner.app/Runner
Identifier=io.vikunja.app
Format=app bundle with Mach-O thin (arm64)
CodeDirectory v=20500 size=35783 flags=0x0(none) hashes=1108+7 location=embedded
Signature size=4790
Authority=Apple Distribution: Vikunja (AB12CD34EF)
Authority=Apple Worldwide Developer Relations Certification Authority
Authority=Apple Root CA
Info.plist entries=44
TeamIdentifier={TEAM}
Sealed Resources version=2 rules=10 files=102
Internal requirements count=1 size=208
'''
ADHOC_DETAILS = '''Executable=/work/ipa/Payload/Runner.app/Runner
Identifier=io.vikunja.app
Format=app bundle with Mach-O thin (arm64)
CodeDirectory v=20400 size=35783 flags=0x2(adhoc) hashes=1108+7 location=embedded
Signature=adhoc
Info.plist entries=44
TeamIdentifier=not set
Sealed Resources version=2 rules=10 files=102
Internal requirements count=0 size=12
'''
# codesign for the release_lib.sh functions: each bundle's answers from
# FAKE_CODESIGN by its folder name, each call logged to FAKE_LOG.
FAKE_CODESIGN = r'''
import json
import os
import sys

argv = sys.argv[1:]
with open(os.environ['FAKE_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(argv) + '\n')
bundle = json.loads(os.environ['FAKE_CODESIGN']).get(os.path.basename(argv[-1]))
if bundle is None:
    sys.exit(f'{argv[-1]}: code object is not signed at all')
if argv[0] == '--verify':
    if not bundle.get('valid', True):
        sys.exit(f'{argv[-1]}: a sealed resource is missing or invalid')
elif argv[:4] == ['-d', '--entitlements', '-', '--xml']:
    sys.stdout.buffer.write(bundle['entitlements'].encode())
elif argv[:2] == ['-d', '-vv']:
    sys.stderr.write(bundle['details'])
elif argv[0] == '-d' and argv[1].startswith('--extract-certificates='):
    if bundle.get('leaf') is not None:
        with open(argv[1].split('=', 1)[1] + '0', 'wb') as f:
            f.write(bytes.fromhex(bundle['leaf']))
else:
    sys.exit(f'fake codesign: unexpected call {argv}')
'''


def app_store_profile(bundle_id='io.vikunja.app', **changes):
    profile = {
        'AppIDName': 'Vikunja',
        'TeamIdentifier': [TEAM],
        'TeamName': 'Vikunja',
        'UUID': UUID,
        'Name': 'Vikunja App Store',
        'Platform': ['iOS', 'xrOS', 'visionOS'],
        'ExpirationDate': datetime.datetime(2027, 11, 30, 12, 0),
        'DeveloperCertificates': [OTHER_CERTIFICATE, CERTIFICATE],
        'Entitlements': {
            'application-identifier': f'{TEAM}.{bundle_id}',
            'com.apple.developer.team-identifier': TEAM,
            'get-task-allow': False,
            'beta-reports-active': True,
            'keychain-access-groups': [f'{TEAM}.*', 'com.apple.token'],
            **GROUPS,
        },
    }
    profile.update(changes)
    return profile


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def run(*arguments, stdin=''):
    return subprocess.run([sys.executable, '-I', SCRIPT, *arguments], input=stdin, capture_output=True, text=True)


def write_zip(path, members):
    """members: (name, Unix mode, content)."""
    with zipfile.ZipFile(path, 'w') as archive:
        for name, mode, content in members:
            info = zipfile.ZipInfo(name)
            info.create_system = 3
            info.external_attr = mode << 16
            archive.writestr(info, content)


def two_central_directories(path, link_target):
    """The finding's zip: the local header names certificate.p12, the central
    directory that ditto meets first makes it a link to link_target, and the
    one that the end record points to a file in Runner.xcarchive."""
    local_name = b'certificate.p12'
    crc = zlib.crc32(link_target)
    local = struct.pack('<IHHHHHIIIHH', 0x04034b50, 10, 0, 0, 0, 0x21, crc, len(link_target), len(link_target),
                        len(local_name), 0) + local_name + link_target

    def central(name, mode):
        return struct.pack('<IHHHHHHIIIHHHHHII', 0x02014b50, 0x315, 10, 0, 0, 0, 0x21, crc, len(link_target),
                           len(link_target), len(name), 0, 0, 0, 0, mode << 16, 0) + name

    first = central(local_name, stat.S_IFLNK | 0o755)
    checked = central(b'Runner.xcarchive/innocent.txt', stat.S_IFREG | 0o644)
    end = struct.pack('<IHHHHIIH', 0x06054b50, 0, 0, 1, 1, len(checked), len(local) + len(first), 0)
    with open(path, 'wb') as f:
        f.write(local + first + checked + end)


def tree(folder):
    """(path, kind, content) below folder, kind 'folder', 'link', 'file' or 'executable'."""
    found = []
    for parent, folders, files in os.walk(folder):
        for name in folders + files:
            path = os.path.join(parent, name)
            mode = os.lstat(path).st_mode
            relative = os.path.relpath(path, folder)
            if stat.S_ISLNK(mode):
                found.append((relative, 'link', os.readlink(path)))
            elif stat.S_ISDIR(mode):
                found.append((relative, 'folder', None))
            else:
                with open(path, 'rb') as f:
                    found.append((relative, 'executable' if mode & 0o100 else 'file', f.read()))
    return sorted(found)


class EntitlementsTest(unittest.TestCase):
    def test_lists_are_subsets(self):
        self.assertEqual(missing_entitlements({'groups': ['a', 'b']}, {'groups': ['b']}), [])
        self.assertEqual(missing_entitlements({'groups': ['a']}, {'groups': ['a', 'b']}), ['groups b'])
        self.assertEqual(missing_entitlements({}, {'groups': ['a']}), ['groups a'])
        self.assertEqual(missing_entitlements({'groups': 'a'}, {'groups': ['a']}), ['groups a'])

    def test_other_values_are_equal(self):
        self.assertEqual(missing_entitlements({'aps-environment': 'production'}, {'aps-environment': 'production'}),
                         [])
        self.assertEqual(missing_entitlements({'aps-environment': 'development'},
                                              {'aps-environment': 'production'}), ['aps-environment'])

    def test_the_committed_entitlements_are_the_app_group(self):
        for path in (RUNNER_ENTITLEMENTS, WIDGETS_ENTITLEMENTS):
            with self.subTest(path), open(path, 'rb') as f:
                self.assertEqual(plistlib.load(f), GROUPS)


class ProfileTest(unittest.TestCase):
    def errors(self, profile, bundle_id='io.vikunja.app', certificate=sha256(CERTIFICATE)):
        return profile_errors(profile, bundle_id, GROUPS, certificate, NOW)

    def test_an_app_store_profile_passes(self):
        self.assertEqual(self.errors(app_store_profile()), [])
        self.assertEqual(self.errors(app_store_profile('io.vikunja.app.widgets'), 'io.vikunja.app.widgets'), [])

    def test_without_a_committed_certificate_any_certificate_passes(self):
        self.assertEqual(self.errors(app_store_profile(DeveloperCertificates=[OTHER_CERTIFICATE]), certificate=''),
                         [])

    def test_the_certificate_must_be_included(self):
        self.assertEqual(self.errors(app_store_profile(DeveloperCertificates=[OTHER_CERTIFICATE])),
                         [f'it does not include the certificate {sha256(CERTIFICATE)}'])

    def test_the_bundle_id(self):
        self.assertEqual(self.errors(app_store_profile(), 'io.vikunja.app.widgets'),
                         [f'it is for {TEAM}.io.vikunja.app, not {TEAM}.io.vikunja.app.widgets'])
        wildcard = app_store_profile()
        wildcard['Entitlements']['application-identifier'] = f'{TEAM}.*'
        self.assertEqual(len(self.errors(wildcard)), 1)

    def test_one_team(self):
        for teams in ([], [TEAM, 'ZZ99YY88XX'], ['lowercase0'], None):
            with self.subTest(teams):
                self.assertIn(f'its TeamIdentifier is {teams!r}, not one team id',
                              self.errors(app_store_profile(TeamIdentifier=teams)))

    def test_only_app_store_profiles(self):
        development = app_store_profile(ProvisionedDevices=['00008110-000A1B2C3D4E5F60'])
        development['Entitlements']['get-task-allow'] = True
        for profile in (development, app_store_profile(ProvisionedDevices=['00008110-000A1B2C3D4E5F60']),
                        app_store_profile(ProvisionsAllDevices=True)):
            with self.subTest(profile):
                self.assertEqual(self.errors(profile),
                                 ['it is a development, ad hoc or enterprise profile, not an App Store one'])

    def test_expired(self):
        expired = app_store_profile(ExpirationDate=datetime.datetime(2026, 11, 30, 11, 59))
        self.assertEqual(self.errors(expired), ['it expired on 2026-11-30 11:59:00'])

    def test_the_app_group(self):
        profile = app_store_profile()
        del profile['Entitlements']['com.apple.security.application-groups']
        self.assertEqual(self.errors(profile),
                         ['it lacks the entitlement com.apple.security.application-groups group.io.vikunja.app'])

    def test_ios_and_a_uuid(self):
        self.assertEqual(self.errors(app_store_profile(Platform=['OSX'])), ['it is not for iOS'])
        self.assertEqual(self.errors(app_store_profile(UUID='Vikunja App Store')), ['it has no UUID'])

    def test_the_command(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'profile.plist')
            with open(path, 'wb') as f:
                plistlib.dump(app_store_profile(), f)
            result = run('profile', path, 'io.vikunja.app', RUNNER_ENTITLEMENTS, sha256(CERTIFICATE))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, f'UUID={UUID}\nTEAM={TEAM}\nEXPIRES=2027-11-30\n')
            result = run('profile', path, 'io.vikunja.app.widgets', WIDGETS_ENTITLEMENTS)
            self.assertEqual(result.returncode, 1)
            self.assertIn('error: the profile for io.vikunja.app.widgets: it is for', result.stderr)
            self.assertEqual(run('profile', path, 'io.vikunja.app', RUNNER_ENTITLEMENTS, 'ABC').returncode, 1)
            with open(path, 'w', encoding='utf-8') as f:
                f.write('not a plist')
            result = run('profile', path, 'io.vikunja.app', RUNNER_ENTITLEMENTS)
            self.assertEqual(result.returncode, 1)
            self.assertIn('cannot be read', result.stderr)


def plist_xml(value, sort_keys=True):
    return plistlib.dumps(value, sort_keys=sort_keys).decode()


class SamePlistTest(unittest.TestCase):
    def test_key_order_does_not_count(self):
        self.assertTrue(same_plist({'a': 1, 'b': [True]}, {'b': [True], 'a': 1}))

    def test_types_and_list_order_count(self):
        self.assertFalse(same_plist({'a': True}, {'a': 1}))
        self.assertFalse(same_plist([False], [0]))
        self.assertFalse(same_plist(['a', 'b'], ['b', 'a']))
        self.assertFalse(same_plist({'a': {'b': 'c'}}, {'a': {'b': 'c', 'd': 'e'}}))


class AdhocTest(unittest.TestCase):
    TWO = {'com.apple.security.application-groups': ['group.io.vikunja.app'], 'aps-environment': 'production'}

    def test_differences(self):
        self.assertEqual(plist_differences(GROUPS, GROUPS), [])
        self.assertEqual(plist_differences({}, GROUPS), ['it lacks com.apple.security.application-groups'])
        self.assertEqual(plist_differences({**GROUPS, 'get-task-allow': True}, GROUPS),
                         ['it has get-task-allow besides'])
        self.assertEqual(plist_differences({'com.apple.security.application-groups': ['group.other']}, GROUPS),
                         ["its com.apple.security.application-groups is ['group.other'], not ['group.io.vikunja.app']"])

    def test_the_command_takes_keys_in_any_order(self):
        with tempfile.TemporaryDirectory() as temp:
            signed = os.path.join(temp, 'signed.plist')
            committed = os.path.join(temp, 'committed.entitlements')
            with open(signed, 'w', encoding='utf-8') as f:
                f.write(plist_xml(self.TWO))
            with open(committed, 'w', encoding='utf-8') as f:
                f.write(plist_xml(dict(sorted(self.TWO.items(), reverse=True)), sort_keys=False))
            with open(signed, encoding='utf-8') as f, open(committed, encoding='utf-8') as g:
                self.assertNotEqual(f.read(), g.read())
            result = run('adhoc', signed, committed)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')
            with open(signed, 'w', encoding='utf-8') as f:
                f.write(plist_xml({**self.TWO, 'aps-environment': 'development'}))
            result = run('adhoc', signed, committed)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, f'error: the ad hoc entitlements are not {committed}: its aps-environment'
                                            " is 'development', not 'production'\n")
            with open(signed, 'w', encoding='utf-8') as f:
                f.write('')
            result = run('adhoc', signed, committed)
            self.assertEqual(result.returncode, 1)
            self.assertIn('cannot be read', result.stderr)


class SignedTest(unittest.TestCase):
    SIGNED = {'application-identifier': f'{TEAM}.io.vikunja.app', 'com.apple.developer.team-identifier': TEAM,
              'get-task-allow': False, 'beta-reports-active': True, **GROUPS}

    def test_a_distribution_signature_passes(self):
        self.assertEqual(signed_errors(self.SIGNED, TEAM, 'io.vikunja.app', GROUPS), [])

    def test_only_the_application_identifier_must_be_added(self):
        self.assertEqual(signed_errors({'application-identifier': f'{TEAM}.io.vikunja.app', **GROUPS}, TEAM,
                                       'io.vikunja.app', GROUPS), [])

    def test_failures(self):
        self.assertEqual(signed_errors(self.SIGNED, 'ZZ99YY88XX', 'io.vikunja.app', GROUPS),
                         [f'it is signed for {TEAM}.io.vikunja.app, not ZZ99YY88XX.io.vikunja.app',
                          f"its entitlement com.apple.developer.team-identifier is '{TEAM}', not 'ZZ99YY88XX'"])
        self.assertEqual(signed_errors({**self.SIGNED, 'get-task-allow': True}, TEAM, 'io.vikunja.app', GROUPS),
                         ['it allows a debugger (get-task-allow)'])
        lost = {key: value for key, value in self.SIGNED.items() if key not in GROUPS}
        self.assertEqual(signed_errors(lost, TEAM, 'io.vikunja.app', GROUPS),
                         ['it lacks the committed entitlement com.apple.security.application-groups'])

    def test_a_keychain_group_of_the_bundle_alone(self):
        self.assertEqual(signed_errors({**self.SIGNED, 'keychain-access-groups': [f'{TEAM}.io.vikunja.app']}, TEAM,
                                       'io.vikunja.app', GROUPS), [])
        widgets = {**self.SIGNED, 'application-identifier': f'{TEAM}.io.vikunja.app.widgets',
                   'keychain-access-groups': [f'{TEAM}.io.vikunja.app.widgets']}
        self.assertEqual(signed_errors(widgets, TEAM, 'io.vikunja.app.widgets', GROUPS), [])
        for groups in ([f'{TEAM}.*'], [f'{TEAM}.io.vikunja.app', 'com.apple.token'], ['com.apple.token'],
                       [f'{TEAM}.io.vikunja.app.widgets'], ['ZZ99YY88XX.io.vikunja.app'], [], f'{TEAM}.io.vikunja.app'):
            with self.subTest(groups):
                self.assertEqual(
                    signed_errors({**self.SIGNED, 'keychain-access-groups': groups}, TEAM, 'io.vikunja.app', GROUPS),
                    [f"its entitlement keychain-access-groups is {groups!r}, not ['{TEAM}.io.vikunja.app']"])
        self.assertEqual(signed_errors({**widgets, 'keychain-access-groups': [f'{TEAM}.io.vikunja.app']}, TEAM,
                                       'io.vikunja.app.widgets', GROUPS),
                         [f"its entitlement keychain-access-groups is ['{TEAM}.io.vikunja.app'],"
                          f" not ['{TEAM}.io.vikunja.app.widgets']"])

    def test_nothing_but_the_committed_and_the_added_keys(self):
        for extra, error in (
                ({'aps-environment': 'production'},
                 'it has the entitlement aps-environment, which is neither committed nor added by the export'),
                ({'com.apple.security.application-groups': ['group.io.vikunja.app', 'group.other']},
                 "its entitlement com.apple.security.application-groups is ['group.io.vikunja.app', 'group.other'],"
                 " not ['group.io.vikunja.app']"),
                ({'beta-reports-active': False}, 'its entitlement beta-reports-active is False, not True'),
                ({'get-task-allow': 0}, 'its entitlement get-task-allow is 0, not False')):
            with self.subTest(extra):
                self.assertEqual(signed_errors({**self.SIGNED, **extra}, TEAM, 'io.vikunja.app', GROUPS), [error])

    def test_the_command(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'signed.plist')
            with open(path, 'wb') as f:
                plistlib.dump(self.SIGNED, f)
            result = run('entitlements', path, TEAM, 'io.vikunja.app', RUNNER_ENTITLEMENTS)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')
            result = run('entitlements', path, TEAM, 'io.vikunja.app.widgets', WIDGETS_ENTITLEMENTS)
            self.assertEqual(result.returncode, 1)
            self.assertIn('error: io.vikunja.app.widgets: it is signed for', result.stderr)


class SignatureTest(unittest.TestCase):
    def test_an_apple_distribution_signature_of_the_team_passes(self):
        self.assertEqual(signature_errors(DETAILS, TEAM), [])

    def test_another_team(self):
        self.assertEqual(signature_errors(DETAILS, 'ZZ99YY88XX'), [
            f'its TeamIdentifier is {TEAM}, not ZZ99YY88XX',
            'it is signed by Apple Distribution: Vikunja (AB12CD34EF), not by an Apple Distribution certificate of'
            ' ZZ99YY88XX'])

    def test_ad_hoc(self):
        self.assertEqual(signature_errors(ADHOC_DETAILS, TEAM), [
            f'its TeamIdentifier is not set, not {TEAM}',
            f'it is signed by no certificate, not by an Apple Distribution certificate of {TEAM}'])

    def test_only_an_apple_distribution_leaf(self):
        for leaf in (f'Apple Development: Vikunja ({TEAM})', f'iPhone Distribution: Vikunja ({TEAM})',
                     f'Apple Distribution: ({TEAM})', f'Apple Distribution: Vikunja ({TEAM}) ',
                     'Apple Worldwide Developer Relations Certification Authority'):
            with self.subTest(leaf):
                details = DETAILS.replace(f'Authority=Apple Distribution: Vikunja ({TEAM})', f'Authority={leaf}')
                self.assertEqual(signature_errors(details, TEAM),
                                 [f'it is signed by {leaf}, not by an Apple Distribution certificate of {TEAM}'])

    def test_the_command(self):
        with tempfile.TemporaryDirectory() as temp:
            details = os.path.join(temp, 'signature.txt')
            leaf = os.path.join(temp, 'leaf-certificate-0')
            with open(details, 'w', encoding='utf-8') as f:
                f.write(DETAILS)
            with open(leaf, 'wb') as f:
                f.write(CERTIFICATE)
            result = run('signature', details, TEAM, 'io.vikunja.app')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')
            result = run('signature', details, TEAM, 'io.vikunja.app', leaf, sha256(CERTIFICATE))
            self.assertEqual(result.returncode, 0, result.stderr)
            result = run('signature', details, TEAM, 'io.vikunja.app', leaf, sha256(OTHER_CERTIFICATE))
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, f'error: io.vikunja.app: its certificate is {sha256(CERTIFICATE)}, not'
                                            f' {sha256(OTHER_CERTIFICATE)}\n')
            os.remove(leaf)
            result = run('signature', details, TEAM, 'io.vikunja.app', leaf, sha256(CERTIFICATE))
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, 'error: io.vikunja.app: it carries no certificate\n')
            self.assertEqual(run('signature', details, 'lowercase0', 'io.vikunja.app').returncode, 2)
            self.assertEqual(run('signature', details, TEAM, 'io.vikunja.app', leaf, 'ABC').returncode, 2)


class ProductsTest(unittest.TestCase):
    def archive(self, temp, application='Applications/Runner.app', products=('Applications/Runner.app/',)):
        archive = os.path.join(temp, 'Runner.xcarchive')
        os.makedirs(os.path.join(archive, 'Products'))
        properties = {'CFBundleIdentifier': 'io.vikunja.app'}
        if application is not None:
            properties['ApplicationPath'] = application
        with open(os.path.join(archive, 'Info.plist'), 'wb') as f:
            plistlib.dump({'ApplicationProperties': properties, 'ArchiveVersion': 2, 'Name': 'Runner'}, f)
        for product in products:
            path = os.path.join(archive, 'Products', product)
            if product.endswith('/'):
                os.makedirs(path)
            else:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, 'wb') as f:
                    f.write(b'x')
        return archive

    def test_runner_app_alone_passes(self):
        with tempfile.TemporaryDirectory() as temp:
            archive = self.archive(temp)
            self.assertEqual(products_errors(archive), [])
            result = run('products', archive)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')

    def test_the_application_path(self):
        for application in ('Applications/Other.app', 'Applications/Runner.app/PlugIns/VikunjaWidgets.appex', None):
            with self.subTest(application), tempfile.TemporaryDirectory() as temp:
                archive = self.archive(temp, application=application)
                self.assertEqual(products_errors(archive), [
                    f'its Info.plist names {application!r} as the application, not Applications/Runner.app'])

    def test_only_runner_app_in_products(self):
        for products, held in (
                (('Applications/Runner.app/', 'Applications/Other.app/'),
                 'Applications, Applications/Other.app, Applications/Runner.app'),
                (('Applications/Runner.app/', 'Library/Frameworks/x.framework/'),
                 'Applications, Applications/Runner.app, Library, Library/Frameworks'),
                (('Applications/Runner.app',), 'Applications, Applications/Runner.app'),
                ((), 'nothing')):
            with self.subTest(products), tempfile.TemporaryDirectory() as temp:
                archive = self.archive(temp, products=products)
                self.assertEqual(products_errors(archive),
                                 [f'Products/ holds {held}, not the folder Applications/Runner.app alone'])
                result = run('products', archive)
                self.assertEqual(result.returncode, 1)
                self.assertIn('; the export would sign another bundle', result.stderr)

    def test_an_unreadable_info_plist(self):
        with tempfile.TemporaryDirectory() as temp:
            archive = self.archive(temp)
            os.remove(os.path.join(archive, 'Info.plist'))
            self.assertEqual(len(products_errors(archive)), 1)
            self.assertIn('its Info.plist cannot be read', products_errors(archive)[0])


class ReleaseLibTest(unittest.TestCase):
    """The iOS checks of release_lib.sh with a fake codesign first on PATH."""
    WIDGETS = 'VikunjaWidgets.appex'

    def setUp(self):
        self.temp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.temp)
        self.bin = os.path.join(self.temp, 'bin')
        os.mkdir(self.bin)
        with open(os.path.join(self.bin, 'codesign'), 'w', encoding='utf-8') as f:
            f.write(f'#!{sys.executable} -I\n{FAKE_CODESIGN}')
        os.chmod(os.path.join(self.bin, 'codesign'), 0o755)
        self.log = os.path.join(self.temp, 'codesign.log')
        self.work = os.path.join(self.temp, 'work')
        os.mkdir(self.work)

    def bash(self, function, *arguments, bundles, signed_bundles=None):
        script = 'set -euo pipefail; source tool/ci/lib.sh; source tool/ci/release_lib.sh; '
        if signed_bundles is not None:
            script += f'IOS_SIGNED_BUNDLES=({" ".join(shlex.quote(line) for line in signed_bundles)}); '
        env = dict(os.environ, PATH=f'{self.bin}:{os.environ["PATH"]}', FAKE_LOG=self.log,
                   FAKE_CODESIGN=json.dumps(bundles))
        return subprocess.run(['bash', '-c', script + function + ' "$@"', 'bash', *arguments], cwd=ROOT, env=env,
                              capture_output=True, text=True)

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log, encoding='utf-8') as f:
            return [json.loads(line) for line in f]

    def test_archived_entitlements_in_another_key_order_pass(self):
        two = {'aps-environment': 'production', **GROUPS}
        committed = os.path.join(self.temp, 'Runner.entitlements')
        with open(committed, 'w', encoding='utf-8') as f:
            f.write(plist_xml(dict(sorted(two.items(), reverse=True)), sort_keys=False))
        signed_bundles = [f'Runner.app io.vikunja.app {committed}']
        result = self.bash('check_ios_archived_entitlements', self.temp, self.work,
                           bundles={'Runner.app': {'entitlements': plist_xml(two)}}, signed_bundles=signed_bundles)
        self.assertEqual(result.returncode, 0, result.stderr)
        for other in ({**two, 'aps-environment': 'development'}, GROUPS, {**two, 'get-task-allow': 1}):
            with self.subTest(other):
                result = self.bash('check_ios_archived_entitlements', self.temp, self.work,
                                   bundles={'Runner.app': {'entitlements': plist_xml(other)}},
                                   signed_bundles=signed_bundles)
                self.assertEqual(result.returncode, 1)
                self.assertIn(f'error: Runner.app in the archive is not signed with exactly the entitlements of'
                              f' {committed}', result.stderr)

    def test_the_committed_entitlements_in_the_archive(self):
        bundles = {'Runner.app': {'entitlements': plist_xml(GROUPS)}, self.WIDGETS: {'entitlements': plist_xml(GROUPS)}}
        result = self.bash('check_ios_archived_entitlements', self.temp, self.work, bundles=bundles)
        self.assertEqual(result.returncode, 0, result.stderr)
        del bundles[self.WIDGETS]
        result = self.bash('check_ios_archived_entitlements', self.temp, self.work, bundles=bundles)
        self.assertEqual(result.returncode, 1)
        self.assertIn('error: VikunjaWidgets.appex in the archive is not signed with exactly', result.stderr)

    def ipa(self):
        path = os.path.join(self.temp, 'Vikunja.ipa')
        write_zip(path, [('Payload/Runner.app/Runner', stat.S_IFREG | 0o755, 'bin'),
                         (f'Payload/Runner.app/PlugIns/{self.WIDGETS}/VikunjaWidgets', stat.S_IFREG | 0o755, 'bin')])
        return path

    def distribution(self, bundle_id='io.vikunja.app', **changes):
        signed = {'application-identifier': f'{TEAM}.{bundle_id}', 'com.apple.developer.team-identifier': TEAM,
                  'get-task-allow': False, 'beta-reports-active': True, **GROUPS}
        return {'entitlements': plist_xml(signed), 'details': DETAILS.replace('io.vikunja.app', bundle_id),
                'leaf': CERTIFICATE.hex(), **changes}

    def signed_ipa(self, *certificate, **bundles):
        bundles = {'Runner.app': self.distribution(), self.WIDGETS: self.distribution('io.vikunja.app.widgets'),
                   **bundles}
        return self.bash('check_ios_ipa_signed', self.ipa(), TEAM, self.work, *certificate, bundles=bundles)

    @unittest.skipUnless(shutil.which('ditto'), 'ditto runs on macOS only')
    def test_a_distribution_signed_ipa_passes(self):
        result = self.signed_ipa(sha256(CERTIFICATE))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f'certificate of the team {TEAM}, the certificate {sha256(CERTIFICATE)}, with their',
                      result.stdout)
        verified = [call[:-1] for call in self.calls() if call[0] == '--verify']
        self.assertEqual(verified, [['--verify', '--strict', '--deep'], ['--verify', '--strict']])
        self.assertEqual(len([call for call in self.calls() if call[1].startswith('--extract-certificates=')]), 2)

    @unittest.skipUnless(shutil.which('ditto'), 'ditto runs on macOS only')
    def test_the_certificate_is_pinned_when_given(self):
        result = self.signed_ipa(sha256(OTHER_CERTIFICATE))
        self.assertEqual(result.returncode, 1)
        self.assertIn(f'error: io.vikunja.app: its certificate is {sha256(CERTIFICATE)},'
                      f' not {sha256(OTHER_CERTIFICATE)}',
                      result.stderr)
        result = self.signed_ipa(sha256(CERTIFICATE), **{self.WIDGETS: self.distribution('io.vikunja.app.widgets',
                                                                                          leaf=None)})
        self.assertEqual(result.returncode, 1)
        self.assertIn('error: io.vikunja.app.widgets: it carries no certificate', result.stderr)

    @unittest.skipUnless(shutil.which('ditto'), 'ditto runs on macOS only')
    def test_each_bundle_may_carry_its_own_keychain_group(self):
        def narrowed(bundle_id, groups):
            return self.distribution(bundle_id, entitlements=plist_xml({
                'application-identifier': f'{TEAM}.{bundle_id}', 'keychain-access-groups': groups, **GROUPS}))

        result = self.signed_ipa(sha256(CERTIFICATE), **{
            'Runner.app': narrowed('io.vikunja.app', [f'{TEAM}.io.vikunja.app']),
            self.WIDGETS: narrowed('io.vikunja.app.widgets', [f'{TEAM}.io.vikunja.app.widgets'])})
        self.assertEqual(result.returncode, 0, result.stderr)
        result = self.signed_ipa(sha256(CERTIFICATE), **{
            self.WIDGETS: narrowed('io.vikunja.app.widgets', [f'{TEAM}.*', 'com.apple.token'])})
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"error: io.vikunja.app.widgets: its entitlement keychain-access-groups is ['{TEAM}.*',"
                      f" 'com.apple.token'], not ['{TEAM}.io.vikunja.app.widgets']", result.stderr)
        self.assertNotIn('Verified', result.stdout)

    @unittest.skipUnless(shutil.which('ditto'), 'ditto runs on macOS only')
    def test_by_hand_any_certificate_of_the_team(self):
        result = self.signed_ipa(**{'Runner.app': self.distribution(leaf=OTHER_CERTIFICATE.hex())})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([call for call in self.calls() if call[1].startswith('--extract-certificates=')], [])

    @unittest.skipUnless(shutil.which('ditto'), 'ditto runs on macOS only')
    def test_failures(self):
        for bundles, error in (
                ({'Runner.app': self.distribution(valid=False)},
                 'error: Runner.app in the IPA has no valid signature:\n  '),
                ({self.WIDGETS: self.distribution('io.vikunja.app.widgets', details=ADHOC_DETAILS)},
                 'error: io.vikunja.app.widgets: its TeamIdentifier is not set'),
                ({'Runner.app': self.distribution(entitlements=plist_xml({
                    'application-identifier': f'{TEAM}.io.vikunja.app', 'aps-environment': 'production', **GROUPS}))},
                 'error: io.vikunja.app: it has the entitlement aps-environment')):
            with self.subTest(error):
                result = self.signed_ipa(sha256(CERTIFICATE), **bundles)
                self.assertEqual(result.returncode, 1)
                self.assertIn(error, result.stderr)
                self.assertNotIn('Verified', result.stdout)


class CertificateTest(unittest.TestCase):
    PEMS = ssl.DER_cert_to_PEM_cert(OTHER_CERTIFICATE) + ssl.DER_cert_to_PEM_cert(CERTIFICATE)

    def test_the_identity_certificate(self):
        sha1 = hashlib.sha1(CERTIFICATE).hexdigest().upper()
        self.assertEqual(certificate_sha256(self.PEMS, sha1), sha256(CERTIFICATE))
        self.assertIsNone(certificate_sha256(self.PEMS, '0' * 40))

    def test_the_command(self):
        result = run('certificate', hashlib.sha1(CERTIFICATE).hexdigest().upper(), stdin=self.PEMS)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, sha256(CERTIFICATE) + '\n')
        result = run('certificate', '0' * 40, stdin=self.PEMS)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(run('certificate', 'not a hash', stdin=self.PEMS).returncode, 2)


class ArchiveTest(unittest.TestCase):
    FILE = stat.S_IFREG | 0o644
    FOLDER = stat.S_IFDIR | 0o755

    def test_the_archive_folder_passes(self):
        self.assertEqual(archive_errors([('Runner.xcarchive/', self.FOLDER),
                                         ('Runner.xcarchive/Products/Applications/Runner.app/Runner',
                                          stat.S_IFREG | 0o755), ('Runner.xcarchive/Info.plist', self.FILE)]), [])

    def test_nothing_outside_it(self):
        for name in ('../x', '/tmp/x', 'Runner.xcarchive/../x', 'Runner.xcarchive/a/../../x', 'Other/x',
                     'Runner.xcarchive\\..\\x', '__MACOSX/Runner.xcarchive/._x', 'x', 'Runner.xcarchive//x',
                     'Runner.xcarchive/./x', 'Runner.xcarchive/x\0.p12', '/'):
            with self.subTest(name):
                self.assertEqual(archive_errors([(name, self.FILE)]), [f'{name!r} is outside Runner.xcarchive'])

    def test_only_folders_and_files_once(self):
        self.assertEqual(archive_errors([('Runner.xcarchive/l', stat.S_IFLNK | 0o755)]),
                         ['Runner.xcarchive/l is a symbolic link'])
        self.assertEqual(archive_errors([('Runner.xcarchive/f', stat.S_IFIFO | 0o644),
                                         ('Runner.xcarchive/n', 0o644), ('Runner.xcarchive/d/', self.FILE),
                                         ('Runner.xcarchive/r', self.FOLDER)]),
                         ['Runner.xcarchive/f is not a plain file (mode 10644)',
                          'Runner.xcarchive/n is not a plain file (mode 644)',
                          'Runner.xcarchive/d/ is not a plain folder (mode 100644)',
                          'Runner.xcarchive/r is not a plain file (mode 40755)'])
        self.assertEqual(archive_errors([('Runner.xcarchive/a', self.FILE), ('Runner.xcarchive/a/', self.FOLDER)]),
                         ['Runner.xcarchive/a/ is in it twice'])
        self.assertEqual(archive_errors([]), ['it is empty'])

    def test_the_command(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'Runner.xcarchive.zip')
            plist = ('Runner.xcarchive/Info.plist', self.FILE, 'plist')
            write_zip(path, [plist])
            result = run('archive', path)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')
            write_zip(path, [plist, ('Runner.xcarchive/link', stat.S_IFLNK | 0o755, '/Users'),
                             *((f'../escape{index}', self.FILE, 'x') for index in range(4))])
            result = run('archive', path)
            self.assertEqual(result.returncode, 1)
            self.assertIn('Runner.xcarchive/link is a symbolic link', result.stderr)
            self.assertIn("'../escape1' is outside Runner.xcarchive; and 2 more", result.stderr)
            with open(path, 'w', encoding='utf-8') as f:
                f.write('not a zip')
            result = run('archive', path)
            self.assertEqual(result.returncode, 1)
            self.assertIn('cannot be read', result.stderr)


class UnpackTest(unittest.TestCase):
    FILE = stat.S_IFREG | 0o644
    FOLDER = stat.S_IFDIR | 0o755

    def test_folders_and_files(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'Runner.xcarchive.zip')
            write_zip(path, [('Runner.xcarchive/', self.FOLDER, ''), ('Runner.xcarchive/Info.plist', 0o100600, 'p'),
                             ('Runner.xcarchive/Products/Applications/Runner.app/Runner', 0o100755, 'bin'),
                             ('Runner.xcarchive/dSYMs/empty/', self.FOLDER, '')])
            result = run('unpack', path, os.path.join(temp, 'out'))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, '')
            self.assertEqual(tree(os.path.join(temp, 'out')), [
                ('Runner.xcarchive', 'folder', None),
                ('Runner.xcarchive/Info.plist', 'file', b'p'),
                ('Runner.xcarchive/Products', 'folder', None),
                ('Runner.xcarchive/Products/Applications', 'folder', None),
                ('Runner.xcarchive/Products/Applications/Runner.app', 'folder', None),
                ('Runner.xcarchive/Products/Applications/Runner.app/Runner', 'executable', b'bin'),
                ('Runner.xcarchive/dSYMs', 'folder', None),
                ('Runner.xcarchive/dSYMs/empty', 'folder', None),
            ])
            self.assertEqual(stat.S_IMODE(os.stat(os.path.join(temp, 'out/Runner.xcarchive/Info.plist')).st_mode),
                             0o644)

    def test_a_local_header_that_names_another_file(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'Runner.xcarchive.zip')
            two_central_directories(path, b'Runner.xcarchive/Products/Applications/Runner.app/leak.p12')
            self.assertEqual(run('archive', path).returncode, 0)
            out = os.path.join(temp, 'out')
            result = run('unpack', path, out)
            self.assertEqual(result.returncode, 1)
            self.assertIn("File name in directory 'Runner.xcarchive/innocent.txt' and header b'certificate.p12' differ",
                          result.stderr)
            self.assertEqual(tree(out), [('Runner.xcarchive', 'folder', None)])

    def test_nothing_written_unless_every_member_passes(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'Runner.xcarchive.zip')
            write_zip(path, [('Runner.xcarchive/a', self.FILE, 'a'),
                             ('Runner.xcarchive/link', stat.S_IFLNK | 0o755, '../../certificate.p12')])
            result = run('unpack', path, os.path.join(temp, 'out'))
            self.assertEqual(result.returncode, 1)
            self.assertIn('Runner.xcarchive/link is a symbolic link', result.stderr)
            self.assertFalse(os.path.lexists(os.path.join(temp, 'out')))

    def test_only_into_a_new_folder_and_never_over_a_file(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'Runner.xcarchive.zip')
            write_zip(path, [('Runner.xcarchive/a', self.FILE, 'a')])
            os.mkdir(os.path.join(temp, 'out'))
            result = run('unpack', path, os.path.join(temp, 'out'))
            self.assertEqual(result.returncode, 1)
            self.assertIn('cannot be unpacked', result.stderr)
            write_zip(path, [('Runner.xcarchive/a', self.FILE, 'a'), ('Runner.xcarchive/a/b', self.FILE, 'b')])
            result = run('unpack', path, os.path.join(temp, 'other'))
            self.assertEqual(result.returncode, 1)
            self.assertIn('is not a folder', result.stderr)

    @unittest.skipUnless(shutil.which('ditto'), 'ditto runs on macOS only')
    def test_the_zip_of_ios_release(self):
        with tempfile.TemporaryDirectory() as temp:
            source = os.path.join(temp, 'source')
            app = os.path.join(source, 'Runner.xcarchive/Products/Applications/Runner.app')
            os.makedirs(os.path.join(app, 'Frameworks/Flutter.framework'))
            os.makedirs(os.path.join(source, 'Runner.xcarchive/dSYMs/empty folder'))
            with open(os.path.join(app, 'Runner'), 'wb') as f:
                f.write(b'bin')
            os.chmod(os.path.join(app, 'Runner'), 0o755)
            with open(os.path.join(app, 'Grüße.json'), 'wb') as f:
                f.write(b'{}')
            path = os.path.join(temp, 'Runner.xcarchive.zip')
            subprocess.run(['ditto', '-c', '-k', '--norsrc', '--noextattr', '--noacl', '--keepParent',
                            os.path.join(source, 'Runner.xcarchive'), path], check=True)
            self.assertEqual(run('archive', path).returncode, 0)
            result = run('unpack', path, os.path.join(temp, 'out'))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(tree(os.path.join(temp, 'out')), tree(source))


class DecodeTest(unittest.TestCase):
    def test_wrapped_base64_into_a_private_file(self):
        data = os.urandom(300)
        encoded = base64.encodebytes(data).decode()
        self.assertIn('\n', encoded.strip())
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'file')
            result = run('decode', path, stdin=encoded)
            self.assertEqual(result.returncode, 0, result.stderr)
            with open(path, 'rb') as f:
                self.assertEqual(f.read(), data)
            self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_only_into_a_new_file(self):
        with tempfile.TemporaryDirectory() as temp:
            existing = os.path.join(temp, 'existing')
            with open(existing, 'wb') as f:
                f.write(b'kept')
            link = os.path.join(temp, 'certificate.p12')
            os.symlink(os.path.join(temp, 'leak.p12'), link)
            for path in (existing, link):
                with self.subTest(path):
                    result = run('decode', path, stdin=base64.b64encode(b'key').decode())
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stderr, f'error: {path} cannot be created: File exists\n')
            with open(existing, 'rb') as f:
                self.assertEqual(f.read(), b'kept')
            self.assertFalse(os.path.lexists(os.path.join(temp, 'leak.p12')))

    def test_not_base64(self):
        with tempfile.TemporaryDirectory() as temp:
            path = os.path.join(temp, 'file')
            for value in ('', '!!!', 'abc'):
                with self.subTest(value):
                    result = run('decode', path, stdin=value)
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(result.stderr, 'error: the value is not base64\n')

    def test_usage(self):
        self.assertEqual(run().returncode, 2)
        self.assertEqual(run('profile').returncode, 2)


if __name__ == '__main__':
    unittest.main()
