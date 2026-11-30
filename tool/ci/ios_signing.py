#!/usr/bin/env python3
"""The signing checks of tool/ci/ios_publish.sh and ios_release.sh (decision log: Releases).

  python3 -I tool/ci/ios_signing.py decode FILE
      Decodes a base64 value on standard input, wrapped or not, into the new
      FILE, readable only by this user; an existing FILE or link fails.
  python3 -I tool/ci/ios_signing.py profile PLIST BUNDLE_ID ENTITLEMENTS [CERTIFICATE]
      PLIST: a provisioning profile decoded with `security cms -D`. It must be
      an unexpired App Store profile of one team for BUNDLE_ID that grants the
      committed ENTITLEMENTS file and, given its SHA-256, includes
      CERTIFICATE. Prints UUID=, TEAM= and EXPIRES= lines.
  python3 -I tool/ci/ios_signing.py adhoc PLIST ENTITLEMENTS
      PLIST: an archived bundle's ad hoc signed entitlements. They must be
      the committed ENTITLEMENTS file, keys in any order.
  python3 -I tool/ci/ios_signing.py entitlements PLIST TEAM BUNDLE_ID ENTITLEMENTS
      PLIST: a signed bundle's entitlements (`codesign -d --entitlements -
      --xml`). They must be the committed ENTITLEMENTS file and only the keys
      an App Store export adds, TEAM's for BUNDLE_ID, without get-task-allow.
  python3 -I tool/ci/ios_signing.py signature DETAILS TEAM BUNDLE_ID [LEAF CERTIFICATE]
      DETAILS: the bundle's `codesign -d -vv`. Its TeamIdentifier must be TEAM
      and its leaf an "Apple Distribution: ... (TEAM)" certificate; given
      them, the leaf's DER file from `codesign -d --extract-certificates`
      must have the SHA-256 CERTIFICATE.
  python3 -I tool/ci/ios_signing.py products ARCHIVE
      ARCHIVE: the unpacked Runner.xcarchive. Its Info.plist must name
      Applications/Runner.app as the application, the only bundle in
      Products/, which the export signs.
  python3 -I tool/ci/ios_signing.py certificate SHA1
      Reads PEM certificates on standard input and prints the SHA-256 of the
      one whose SHA-1 is SHA1, as `security find-identity` names it.
  python3 -I tool/ci/ios_signing.py archive ZIP
      ZIP: the archive that ios_release.sh --archive packs. Every member must
      be a folder or a file in Runner.xcarchive/, without .. or a symbolic
      link.
  python3 -I tool/ci/ios_signing.py unpack ZIP DIR
      Checks ZIP as archive does and unpacks it into the new folder DIR by the
      same central directory, files with mode 0755 or 0644. ditto would write
      by the local headers instead, and take a symbolic link from another
      central directory than the one checked.

Errors go to standard error with exit status 1; no value read from standard
input is printed.
"""
import base64
import binascii
import datetime
import hashlib
import os
import plistlib
import re
import shutil
import ssl
import stat
import sys
import zipfile

TEAM = re.compile(r'[A-Z0-9]{10}')
UUID = re.compile(r'[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}')
SHA1 = re.compile(r'[0-9A-Fa-f]{40}')
SHA256 = re.compile(r'[0-9a-f]{64}')
PEM = re.compile(r'-----BEGIN CERTIFICATE-----.+?-----END CERTIFICATE-----', re.S)
USAGE = """usage: ios_signing.py decode FILE
       ios_signing.py profile PLIST BUNDLE_ID ENTITLEMENTS [CERTIFICATE]
       ios_signing.py adhoc PLIST ENTITLEMENTS
       ios_signing.py entitlements PLIST TEAM BUNDLE_ID ENTITLEMENTS
       ios_signing.py signature DETAILS TEAM BUNDLE_ID [LEAF CERTIFICATE]
       ios_signing.py products ARCHIVE
       ios_signing.py certificate SHA1
       ios_signing.py archive ZIP
       ios_signing.py unpack ZIP DIR"""


def missing_entitlements(granted, required):
    """A required list must be a subset of the granted one, any other value
    equal to it."""
    missing = []
    for key, value in sorted(required.items()):
        have = granted.get(key)
        if isinstance(value, list):
            missing += [f'{key} {item}' for item in value if not isinstance(have, list) or item not in have]
        elif have != value:
            missing.append(key)
    return missing


def profile_errors(profile, bundle_id, required, certificate, now):
    errors = []
    teams = profile.get('TeamIdentifier')
    team = teams[0] if isinstance(teams, list) and len(teams) == 1 else ''
    if not isinstance(team, str) or not TEAM.fullmatch(team):
        errors.append(f'its TeamIdentifier is {teams!r}, not one team id')
    if not isinstance(profile.get('UUID'), str) or not UUID.fullmatch(profile['UUID']):
        errors.append('it has no UUID')
    entitlements = profile.get('Entitlements')
    if not isinstance(entitlements, dict):
        entitlements = {}
    identifier = entitlements.get('application-identifier')
    if identifier != f'{team}.{bundle_id}':
        errors.append(f'it is for {identifier}, not {team}.{bundle_id}')
    if 'ProvisionedDevices' in profile or profile.get('ProvisionsAllDevices') or entitlements.get('get-task-allow'):
        errors.append('it is a development, ad hoc or enterprise profile, not an App Store one')
    if 'iOS' not in (profile.get('Platform') or []):
        errors.append('it is not for iOS')
    expires = profile.get('ExpirationDate')
    if not isinstance(expires, datetime.datetime) or expires <= now:
        errors.append(f'it expired on {expires}')
    errors += [f'it lacks the entitlement {item}' for item in missing_entitlements(entitlements, required)]
    if certificate:
        included = {hashlib.sha256(der).hexdigest() for der in profile.get('DeveloperCertificates') or []
                    if isinstance(der, bytes)}
        if certificate not in included:
            errors.append(f'it does not include the certificate {certificate}')
    return errors


def same_plist(a, b):
    # By type too: plistlib reads <true/> as True, which equals the integer 1.
    if type(a) is not type(b):
        return False
    if isinstance(a, dict):
        return a.keys() == b.keys() and all(same_plist(a[key], b[key]) for key in a)
    if isinstance(a, list):
        return len(a) == len(b) and all(map(same_plist, a, b))
    return a == b


def plist_differences(signed, committed):
    differences = []
    for key in sorted(signed.keys() | committed.keys()):
        if key not in signed:
            differences.append(f'it lacks {key}')
        elif key not in committed:
            differences.append(f'it has {key} besides')
        elif not same_plist(signed[key], committed[key]):
            differences.append(f'its {key} is {signed[key]!r}, not {committed[key]!r}')
    return differences


def export_entitlements(team, bundle_id):
    """What an App Store export signs a bundle with beside its committed
    entitlements; only application-identifier is always there."""
    # Xcode may narrow the profile's keychain-access-groups (TEAM.*) to the
    # bundle's application identifier, its default access group anyway, so
    # that list alone shares nothing; any other list still fails.
    return {'application-identifier': f'{team}.{bundle_id}', 'com.apple.developer.team-identifier': team,
            'beta-reports-active': True, 'get-task-allow': False,
            'keychain-access-groups': [f'{team}.{bundle_id}']}


def signed_errors(entitlements, team, bundle_id, committed):
    expected = {**committed, **export_entitlements(team, bundle_id)}
    errors = []
    identifier = entitlements.get('application-identifier')
    if identifier != expected['application-identifier']:
        errors.append(f'it is signed for {identifier}, not {team}.{bundle_id}')
    if entitlements.get('get-task-allow'):
        errors.append('it allows a debugger (get-task-allow)')
    for key, value in sorted(entitlements.items()):
        if key not in expected:
            errors.append(f'it has the entitlement {key}, which is neither committed nor added by the export')
        elif key == 'application-identifier' or (key == 'get-task-allow' and value):
            continue
        elif not same_plist(value, expected[key]):
            errors.append(f'its entitlement {key} is {value!r}, not {expected[key]!r}')
    errors += [f'it lacks the committed entitlement {key}' for key in sorted(committed) if key not in entitlements]
    return errors


def signature_errors(details, team):
    """details: `codesign -d -vv`, whose first Authority is the leaf."""
    lines = details.splitlines()
    teams = [line.removeprefix('TeamIdentifier=') for line in lines if line.startswith('TeamIdentifier=')]
    authorities = [line.removeprefix('Authority=') for line in lines if line.startswith('Authority=')]
    errors = []
    if teams != [team]:
        errors.append(f'its TeamIdentifier is {" ".join(teams) or "missing"}, not {team}')
    leaf = authorities[0] if authorities else ''
    if not re.fullmatch(rf'Apple Distribution: .+ \({re.escape(team)}\)', leaf):
        errors.append(f'it is signed by {leaf or "no certificate"}, not by an Apple Distribution certificate of {team}')
    return errors


def products_errors(archive):
    try:
        info = load_plist(os.path.join(archive, 'Info.plist'))
    except (OSError, ValueError, plistlib.InvalidFileException) as e:
        return [f'its Info.plist cannot be read: {e}']
    errors = []
    properties = info.get('ApplicationProperties')
    application = properties.get('ApplicationPath') if isinstance(properties, dict) else None
    if application != 'Applications/Runner.app':
        errors.append(f'its Info.plist names {application!r} as the application, not Applications/Runner.app')
    products = os.path.join(archive, 'Products')
    held = []
    for name in sorted(os.listdir(products)) if os.path.isdir(products) else []:
        held.append(name)
        if os.path.isdir(os.path.join(products, name)):
            held += [f'{name}/{inner}' for inner in sorted(os.listdir(os.path.join(products, name)))]
    if held != ['Applications', 'Applications/Runner.app'] or not os.path.isdir(
            os.path.join(products, 'Applications/Runner.app')):
        errors.append(f'Products/ holds {", ".join(held) or "nothing"}, not the folder Applications/Runner.app alone')
    return errors


def certificate_sha256(pems, sha1):
    for pem in PEM.findall(pems):
        der = ssl.PEM_cert_to_DER_cert(pem)
        if hashlib.sha1(der).hexdigest() == sha1.lower():
            return hashlib.sha256(der).hexdigest()
    return None


def member_name(info):
    # ditto writes UTF-8 names without the UTF-8 flag, which zipfile reads as cp437.
    if info.flag_bits & 0x800:
        return info.orig_filename
    return info.orig_filename.encode('cp437').decode('utf-8')


def archive_errors(members):
    """members: (name, Unix mode) of each member of the packed archive."""
    errors = []
    seen = set()
    for name, mode in members:
        parts = name.removesuffix('/').split('/')
        if (name.startswith('/') or '\\' in name or '\0' in name or parts[0] != 'Runner.xcarchive'
                or any(part in ('', '.', '..') for part in parts)):
            errors.append(f'{name!r} is outside Runner.xcarchive')
        elif stat.S_ISLNK(mode):
            errors.append(f'{name} is a symbolic link')
        elif not (stat.S_ISDIR(mode) if name.endswith('/') else stat.S_ISREG(mode)):
            errors.append(f'{name} is not a plain {"folder" if name.endswith("/") else "file"} (mode {mode:o})')
        elif '/'.join(parts) in seen:
            errors.append(f'{name} is in it twice')
        seen.add('/'.join(parts))
    return errors if members else ['it is empty']


def read_archive(archive):
    members = [(info, member_name(info)) for info in archive.infolist()]
    errors = archive_errors([(name, info.external_attr >> 16) for info, name in members])
    if errors:
        more = f'; and {len(errors) - 3} more' if len(errors) > 3 else ''
        raise ValueError('; '.join(errors[:3]) + more)
    return members


def unpack(archive, folder):
    """Creates only folders and files, never through an existing path."""
    members = read_archive(archive)
    os.mkdir(folder, 0o755)
    for info, name in members:
        parts = name.removesuffix('/').split('/')
        path = folder
        for part in parts if name.endswith('/') else parts[:-1]:
            path = os.path.join(path, part)
            try:
                os.mkdir(path, 0o755)
            except FileExistsError:
                if not stat.S_ISDIR(os.lstat(path).st_mode):
                    raise ValueError(f'{name}: {path} is not a folder') from None
        if name.endswith('/'):
            continue
        mode = 0o755 if info.external_attr >> 16 & 0o111 else 0o644
        with archive.open(info) as source:
            fd = os.open(os.path.join(path, parts[-1]), os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
            with os.fdopen(fd, 'wb') as target:
                shutil.copyfileobj(source, target)


def load_plist(path):
    with open(path, 'rb') as f:
        value = plistlib.load(f)
    if not isinstance(value, dict):
        raise ValueError(f'{path} is not a dictionary')
    return value


def utc_now():
    # plistlib reads dates as naive UTC.
    return datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)


def fail(message):
    print(f'error: {message}', file=sys.stderr)
    return 1


def main(argv):
    command, arguments = (argv[0], argv[1:]) if argv else ('', [])
    if command == 'decode' and len(arguments) == 1:
        try:
            data = base64.b64decode(sys.stdin.read(), validate=False)
        except (binascii.Error, ValueError):
            data = b''
        if not data:
            return fail('the value is not base64')
        try:
            fd = os.open(arguments[0], os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        except OSError as e:
            return fail(f'{arguments[0]} cannot be created: {e.strerror}')
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
        return 0
    if command == 'profile' and len(arguments) in (3, 4):
        path, bundle_id, required_path = arguments[:3]
        certificate = arguments[3] if len(arguments) == 4 else ''
        if certificate and not SHA256.fullmatch(certificate):
            return fail(f'{certificate} is not a SHA-256 in lowercase hex')
        try:
            profile = load_plist(path)
        except (OSError, ValueError, plistlib.InvalidFileException) as e:
            return fail(f'the profile for {bundle_id} cannot be read: {e}')
        errors = profile_errors(profile, bundle_id, load_plist(required_path), certificate, utc_now())
        if errors:
            return fail(f'the profile for {bundle_id}: ' + '; '.join(errors))
        print(f"UUID={profile['UUID']}\nTEAM={profile['TeamIdentifier'][0]}\n"
              f"EXPIRES={profile['ExpirationDate']:%Y-%m-%d}")
        return 0
    if command == 'adhoc' and len(arguments) == 2:
        try:
            signed = load_plist(arguments[0])
        except (OSError, ValueError, plistlib.InvalidFileException) as e:
            return fail(f'the ad hoc entitlements cannot be read: {e}')
        differences = plist_differences(signed, load_plist(arguments[1]))
        if differences:
            return fail(f'the ad hoc entitlements are not {arguments[1]}: ' + '; '.join(differences))
        return 0
    if command == 'entitlements' and len(arguments) == 4:
        path, team, bundle_id, required_path = arguments
        try:
            entitlements = load_plist(path)
        except (OSError, ValueError, plistlib.InvalidFileException) as e:
            return fail(f'the entitlements of {bundle_id} cannot be read: {e}')
        errors = signed_errors(entitlements, team, bundle_id, load_plist(required_path))
        if errors:
            return fail(f'{bundle_id}: ' + '; '.join(errors))
        return 0
    if (command == 'signature' and len(arguments) in (3, 5) and TEAM.fullmatch(arguments[1])
            and (len(arguments) == 3 or SHA256.fullmatch(arguments[4]))):
        path, team, bundle_id = arguments[:3]
        with open(path, encoding='utf-8', errors='replace') as f:
            errors = signature_errors(f.read(), team)
        if len(arguments) == 5:
            leaf, certificate = arguments[3:]
            try:
                with open(leaf, 'rb') as f:
                    found = hashlib.sha256(f.read()).hexdigest()
            except FileNotFoundError:
                found = None
            if found is None:
                errors.append('it carries no certificate')
            elif found != certificate:
                errors.append(f'its certificate is {found}, not {certificate}')
        if errors:
            return fail(f'{bundle_id}: ' + '; '.join(errors))
        return 0
    if command == 'products' and len(arguments) == 1:
        errors = products_errors(arguments[0])
        if errors:
            return fail(f'{arguments[0]}: ' + '; '.join(errors) + '; the export would sign another bundle')
        return 0
    if command == 'certificate' and len(arguments) == 1 and SHA1.fullmatch(arguments[0]):
        found = certificate_sha256(sys.stdin.read(), arguments[0])
        if found is None:
            return fail(f'no certificate with the SHA-1 {arguments[0]}')
        print(found)
        return 0
    if command in ('archive', 'unpack') and len(arguments) == (1 if command == 'archive' else 2):
        try:
            with zipfile.ZipFile(arguments[0]) as archive:
                if command == 'archive':
                    read_archive(archive)
                else:
                    unpack(archive, arguments[1])
        except (OSError, UnicodeDecodeError, zipfile.BadZipFile) as e:
            return fail(f'{arguments[0]} cannot be {"read" if command == "archive" else "unpacked"}: {e}')
        except ValueError as e:
            return fail(f'{arguments[0]}: {e}')
        return 0
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
