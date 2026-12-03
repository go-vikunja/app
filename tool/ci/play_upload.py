#!/usr/bin/env python3
"""Uploads a signed bundle to a Google Play track (decision log: Releases).

  python3 -I tool/ci/play_upload.py --package P --bundle F --version-code N
      --track beta|production --release-name S --metadata-dir D
      [--user-fraction F] [--service-account-file F] [--api-root URL]
      [--changes-not-sent-for-review] [--dry-run]

beta gets a completed release, production a staged rollout (inProgress) to
--user-fraction of the users. A versionCode already on the track is skipped.
The release notes, Play's "What's new", are D/<language>/changelogs/<N>.txt
(fastlane's layout, D = fastlane/metadata/android) of every language that
has one: production needs en-US's, beta takes what is there. They are
checked before any request, with --dry-run too.
Play refuses a commit with 400 while changes in the Play Console must be
sent for review there; --changes-not-sent-for-review commits the edit
anyway, without sending it for review, and is refused with 400 once Play
sends changes for review automatically again (docs/releasing.md).
Standard library only, so that no third-party code handles the service
account's key: openssl gets the key through stdin, and the access token is
masked on GitHub Actions. --dry-run prints the calls and reads no
credential. Exit 0 when done or already there, 1 on an error, 2 on a usage
error.
"""
import argparse
import base64
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_API_ROOT = 'https://androidpublisher.googleapis.com'
DEFAULT_TOKEN_URI = 'https://oauth2.googleapis.com/token'
SCOPE = 'https://www.googleapis.com/auth/androidpublisher'
JWT_BEARER = 'urn:ietf:params:oauth:grant-type:jwt-bearer'
TIMEOUT = 60
UPLOAD_TIMEOUT = 900
MAX_VERSION_CODE = 2_100_000_000
LOCAL_HOSTS = ('127.0.0.1', 'localhost')
PACKAGE = re.compile(r'[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+')
VERSION_CODE = re.compile(r'[1-9][0-9]*')
LANGUAGE = re.compile(r'[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})*')
DEFAULT_LANGUAGE = 'en-US'
RELEASE_NOTES_LIMIT = 500
SIGNING_FAILED = "openssl could not sign with the service account's private_key"
NOT_SENT_FOR_REVIEW = re.compile(r'changesNotSentForReview|cannot be sent for review automatically', re.IGNORECASE)
NOT_SENT_FOR_REVIEW_HINT = (
    'Play takes this edit only without sending it for review, so nothing was committed. Send the changes '
    'waiting in the Play Console for review (Publishing overview) and re-run, or commit this release unsent '
    'with --changes-not-sent-for-review (in the release workflow the repository variable '
    'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW=true) and send it for review there afterwards '
    '(docs/releasing.md, "When the publish job fails")')
SENT_AUTOMATICALLY = re.compile(r'changesNotSentForReview must not be set|are sent for review automatically',
                                re.IGNORECASE)
SENT_AUTOMATICALLY_HINT = (
    'Play sends changes for review automatically again and takes this edit only without '
    '--changes-not-sent-for-review, so nothing was committed. Drop it (in the release workflow delete the '
    'repository variable VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW) and re-run '
    '(docs/releasing.md, "When the publish job fails")')


class PlayError(Exception):
    def __init__(self, message, status=None, detail='', reasons=()):
        super().__init__(message)
        self.status = status
        self.detail = detail
        self.reasons = reasons


class NoRedirect(urllib.request.HTTPRedirectHandler):
    # urllib would send the bearer token on to wherever a redirect points.
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def https_or_local(url):
    parts = urllib.parse.urlsplit(url)
    if not parts.hostname:
        return False
    return parts.scheme == 'https' or (parts.scheme == 'http' and parts.hostname in LOCAL_HOSTS)


def parse_arguments(argv):
    parser = argparse.ArgumentParser(prog='tool/ci/play_upload.py',
                                     description='Uploads a signed bundle to a Google Play track.')
    parser.add_argument('--package', required=True)
    parser.add_argument('--bundle', required=True)
    parser.add_argument('--version-code', required=True)
    parser.add_argument('--track', required=True, choices=('beta', 'production'))
    parser.add_argument('--release-name', required=True)
    parser.add_argument('--metadata-dir', required=True)
    parser.add_argument('--user-fraction')
    parser.add_argument('--service-account-file')
    parser.add_argument('--api-root', default=DEFAULT_API_ROOT)
    parser.add_argument('--changes-not-sent-for-review', action='store_true')
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args(argv)

    if not PACKAGE.fullmatch(args.package):
        parser.error(f'--package {args.package!r} is not an application id')
    if not VERSION_CODE.fullmatch(args.version_code) or int(args.version_code) > MAX_VERSION_CODE:
        parser.error(f'--version-code must be an integer from 1 to {MAX_VERSION_CODE:,}')
    args.version_code = int(args.version_code)
    if not args.release_name.strip():
        parser.error('--release-name is empty')
    if args.track == 'production':
        if args.user_fraction is None:
            parser.error('--user-fraction is required for production')
        try:
            fraction = float(args.user_fraction)
        except ValueError:
            fraction = math.nan
        if not 0 < fraction < 1:
            parser.error('--user-fraction must lie strictly between 0 and 1')
        args.user_fraction = fraction
    elif args.user_fraction is not None:
        parser.error('--user-fraction is only for production')
    if not os.path.isfile(args.bundle):
        parser.error(f'--bundle {args.bundle} is not a file')
    if not os.path.isdir(args.metadata_dir):
        parser.error(f'--metadata-dir {args.metadata_dir} is not a directory')
    if not https_or_local(args.api_root):
        parser.error('--api-root must be an https URL (http only for 127.0.0.1 or localhost)')
    args.api_root = args.api_root.rstrip('/')
    if not args.dry_run and not args.service_account_file:
        parser.error('--service-account-file is required without --dry-run')
    return args


def changelog_path(args, language):
    return os.path.join(args.metadata_dir, language, 'changelogs', f'{args.version_code}.txt')


def release_notes(args):
    try:
        languages = sorted(os.listdir(args.metadata_dir))
    except OSError as error:
        raise PlayError(f'cannot list {args.metadata_dir}: {error.strerror}') from None
    notes = []
    for language in languages:
        path = changelog_path(args, language)
        if language.startswith('.') or not os.path.isfile(path):
            continue
        if not LANGUAGE.fullmatch(language):
            raise PlayError(f'{path}: {language!r} is not a language tag')
        try:
            with open(path, encoding='utf-8') as f:
                text = f.read().strip()
        except (OSError, UnicodeDecodeError):
            raise PlayError(f'cannot read {path} as UTF-8') from None
        if not text:
            raise PlayError(f'{path} is empty')
        if len(text) > RELEASE_NOTES_LIMIT:
            raise PlayError(f'{path} has {len(text)} characters, Play takes {RELEASE_NOTES_LIMIT}')
        notes.append({'language': language, 'text': text})
    if args.track == 'production' and DEFAULT_LANGUAGE not in [note['language'] for note in notes]:
        raise PlayError(f"production needs Play's What's new in {DEFAULT_LANGUAGE}, the default listing language: "
                        f'{changelog_path(args, DEFAULT_LANGUAGE)} is missing')
    return notes


def notes_languages(args):
    return ', '.join(note['language'] for note in args.release_notes)


def release_body(args):
    release = {'name': args.release_name, 'versionCodes': [str(args.version_code)]}
    if args.track == 'production':
        release.update(status='inProgress', userFraction=args.user_fraction)
    else:
        release['status'] = 'completed'
    if args.release_notes:
        release['releaseNotes'] = args.release_notes
    return release


def api_urls(args):
    return (f'{args.api_root}/androidpublisher/v3/applications/{args.package}',
            f'{args.api_root}/upload/androidpublisher/v3/applications/{args.package}')


def commit_query(args):
    return '?changesNotSentForReview=true' if args.changes_not_sent_for_review else ''


def print_dry_run(args):
    base, upload = api_urls(args)
    code = args.version_code
    track = {'track': args.track, 'releases': [release_body(args)]}
    print('Would get an access token for the service account (JWT bearer grant, scope androidpublisher) '
          'from its token_uri')
    print(f'Would POST {base}/edits (edits.insert)')
    print(f'Would GET {base}/edits/<edit>/tracks/{args.track} (tracks.get), and stop there, deleting the edit, '
          f'if versionCode {code} is already on {args.track}')
    print(f'Would POST {upload}/edits/<edit>/bundles?uploadType=media (bundles.upload) with '
          f'{os.path.basename(args.bundle)}, {os.path.getsize(args.bundle)} bytes; '
          f"the answer's versionCode must be {code}")
    source = changelog_path(args, '<language>')
    if args.release_notes:
        print(f"Would send Play's What's new in {notes_languages(args)}, from {source}")
    else:
        print(f"Would send no What's new: there is no {source}")
    print(f'Would PUT {base}/edits/<edit>/tracks/{args.track} (tracks.update) with {json.dumps(track)}')
    unsent = ', which does not send the changes for review' if args.changes_not_sent_for_review else ''
    print(f'Would POST {base}/edits/<edit>:commit{commit_query(args)} (edits.commit){unsent}')


def read_service_account(path):
    try:
        with open(path, encoding='utf-8') as f:
            text = f.read()
    except (OSError, UnicodeDecodeError):
        raise PlayError('cannot read the service account file') from None
    try:
        account = json.loads(text)
    except ValueError:
        raise PlayError('the service account file is not JSON') from None
    if not isinstance(account, dict):
        raise PlayError('the service account JSON is not an object')
    for field in ('client_email', 'private_key'):
        if not isinstance(account.get(field), str) or not account[field]:
            raise PlayError(f'the service account JSON has no {field}')
    token_uri = account.get('token_uri') or DEFAULT_TOKEN_URI
    if not isinstance(token_uri, str) or not https_or_local(token_uri):
        raise PlayError("the service account's token_uri is not an https URL")
    return account['client_email'], account['private_key'], token_uri


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode('ascii')


def signed_jwt(client_email, private_key, token_uri, now):
    header = b64url(json.dumps({'alg': 'RS256', 'typ': 'JWT'}, separators=(',', ':')).encode())
    claims = b64url(json.dumps({'iss': client_email, 'scope': SCOPE, 'aud': token_uri, 'iat': now,
                                'exp': now + 3600}, separators=(',', ':')).encode())
    with tempfile.TemporaryDirectory() as directory:
        path = os.path.join(directory, 'jwt-signing-input')
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'wb') as f:
            f.write(f'{header}.{claims}'.encode('ascii'))
        try:
            # openssl's messages can quote the key, so they are never shown.
            result = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', '/dev/stdin', path],
                                    input=private_key.encode('utf-8'), capture_output=True, check=False,
                                    timeout=TIMEOUT)
        except (OSError, subprocess.SubprocessError):
            raise PlayError(SIGNING_FAILED) from None
    if result.returncode != 0 or not result.stdout:
        raise PlayError(SIGNING_FAILED)
    return f'{header}.{claims}.{b64url(result.stdout)}'


def api_error(error):
    """(message, reasons) of Google's error answer: reasons are its status and its details' reasons."""
    try:
        payload = json.loads(error.read())
    except (OSError, ValueError):
        return '', ()
    finally:
        error.close()
    if not isinstance(payload, dict):
        return '', ()
    detail = payload.get('error')
    reasons = ()
    if isinstance(detail, dict):
        message = detail.get('message')
        entries = detail.get('details') if isinstance(detail.get('details'), list) else []
        found = [detail.get('status')] + [entry.get('reason') for entry in entries if isinstance(entry, dict)]
        reasons = tuple(reason for reason in found if isinstance(reason, str) and reason)
    elif isinstance(detail, str):
        description = payload.get('error_description')
        message = f'{detail}: {description}' if isinstance(description, str) else detail
    else:
        message = None
    return (' '.join(message.split())[:500] if isinstance(message, str) else ''), reasons


def send(method, url, what, *, token=None, body=None, data=None, content_type=None, timeout=TIMEOUT,
         missing_ok=False):
    headers = {'Accept': 'application/json'}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    if body is not None:
        data = json.dumps(body).encode('utf-8')
        content_type = 'application/json'
    if content_type:
        headers['Content-Type'] = content_type
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with OPENER.open(request, timeout=timeout) as response:
            raw = response.read()
    except urllib.error.HTTPError as error:
        if missing_ok and error.code == 404:
            error.close()
            return None
        message, reasons = api_error(error)
        raise PlayError(f'{what} answered HTTP {error.code}' + (f': {message}' if message else ''),
                        status=error.code, detail=message, reasons=reasons) from None
    except OSError as error:
        raise PlayError(f'{what} failed: {getattr(error, "reason", None) or error}') from None
    if not raw.strip():
        return {}
    try:
        answer = json.loads(raw)
    except ValueError:
        raise PlayError(f'{what} did not answer JSON') from None
    if not isinstance(answer, dict):
        raise PlayError(f'{what} did not answer a JSON object')
    return answer


def access_token(service_account_file):
    client_email, private_key, token_uri = read_service_account(service_account_file)
    assertion = signed_jwt(client_email, private_key, token_uri, int(time.time()))
    form = urllib.parse.urlencode({'grant_type': JWT_BEARER, 'assertion': assertion}).encode('ascii')
    answer = send('POST', token_uri, 'the token request', data=form,
                  content_type='application/x-www-form-urlencoded')
    token = answer.get('access_token')
    if not isinstance(token, str) or not token:
        raise PlayError('the token endpoint answered without an access_token')
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        masked = token.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')
        print(f'::add-mask::{masked}', flush=True)
    return token


def on_track(track, version_code):
    for release in track.get('releases') or []:
        if not isinstance(release, dict):
            continue
        if str(version_code) in [str(code) for code in release.get('versionCodes') or []]:
            return True
    return False


def delete_edit(edit_url, token):
    try:
        send('DELETE', edit_url, 'edits.delete', token=token)
    except PlayError as error:
        print(f'warning: {error}', file=sys.stderr)


def publish(args):
    code = args.version_code
    token = access_token(args.service_account_file)
    base, upload = api_urls(args)
    edit = send('POST', f'{base}/edits', 'edits.insert', token=token, body={})
    edit_id = edit.get('id')
    if not isinstance(edit_id, str) or not edit_id:
        raise PlayError('edits.insert answered without an edit id')
    edit_path = f'/edits/{urllib.parse.quote(edit_id, safe="")}'
    edit_url = base + edit_path
    track_url = f'{edit_url}/tracks/{args.track}'
    release = release_body(args)
    try:
        if on_track(send('GET', track_url, 'tracks.get', token=token, missing_ok=True) or {}, code):
            print(f'versionCode {code} is already on {args.track}')
            delete_edit(edit_url, token)
            return 0
        try:
            with open(args.bundle, 'rb') as f:
                bundle = f.read()
        except OSError as error:
            raise PlayError(f'cannot read {args.bundle}: {error.strerror}') from None
        print(f'Uploading {os.path.basename(args.bundle)} ({len(bundle)} bytes) to Google Play')
        uploaded = send('POST', f'{upload}{edit_path}/bundles?uploadType=media', 'bundles.upload', token=token,
                        data=bundle, content_type='application/octet-stream', timeout=UPLOAD_TIMEOUT)
        if str(uploaded.get('versionCode')) != str(code):
            raise PlayError(f'bundles.upload answered versionCode {uploaded.get("versionCode")}, '
                            f'the release has {code}')
        send('PUT', track_url, 'tracks.update', token=token, body={'track': args.track, 'releases': [release]})
        try:
            send('POST', f'{edit_url}:commit{commit_query(args)}', 'edits.commit', token=token)
        except PlayError as error:
            pattern, hint = ((SENT_AUTOMATICALLY, SENT_AUTOMATICALLY_HINT) if args.changes_not_sent_for_review
                             else (NOT_SENT_FOR_REVIEW, NOT_SENT_FOR_REVIEW_HINT))
            if error.status == 400 and pattern.search(error.detail):
                raise PlayError(f'{error}\n{hint}') from None
            raise
    except PlayError:
        delete_edit(edit_url, token)
        raise
    detail = release['status'] + (f', {args.user_fraction:g}' if args.track == 'production' else '')
    notes = f"with the What's new in {notes_languages(args)}" if args.release_notes else "without a What's new"
    unsent = ', without sending it for review' if args.changes_not_sent_for_review else ''
    print(f'Committed versionCode {code} to {args.track} ({detail}) {notes}{unsent}')
    if args.changes_not_sent_for_review:
        reminder = f'send versionCode {code} for review in the Play Console (Publishing overview)'
        print(f'warning: {reminder}', file=sys.stderr)
        if os.environ.get('GITHUB_ACTIONS') == 'true':
            print(f'::warning title=Not sent for review on Google Play::{reminder}')
    return 0


def main(argv):
    args = parse_arguments(argv)
    try:
        args.release_notes = release_notes(args)
        if args.dry_run:
            print_dry_run(args)
            return 0
        return publish(args)
    except PlayError as error:
        print(f'error: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
