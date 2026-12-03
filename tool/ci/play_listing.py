#!/usr/bin/env python3
"""Uploads the Play store listing to Google Play (decision log: Releases).

  python3 -I tool/ci/play_listing.py [--root DIR] [--package P] [--service-account-file F]
      [--api-root URL] [--changes-not-sent-for-review] [--dry-run]

For each listing language of tool/check_store_metadata.py (en-US, de-DE):
the title, the short and the full description of
fastlane/metadata/android/<language>/, its phoneScreenshots,
sevenInchScreenshots and tenInchScreenshots in file-name order, and the icon
and the feature graphic: the language's own images/icon.png and
images/featureGraphic.png, else those of branding/png/. Only what differs
from Play is sent; when nothing does, the edit is deleted and nothing is
committed. Play's other languages, a listing's video and screenshots of a
type the repository has none of stay as they are. The commit fails rather
than cancel changes in review (changesInReviewBehavior=ERROR_IF_IN_REVIEW);
--changes-not-sent-for-review commits without sending the changes for
review (docs/releasing.md). The store metadata check and Play's limits run
before any request, with --dry-run too.
Standard library only, through tool/ci/play_upload.py's sign-in and
requests. --dry-run prints the calls and reads no credential. Exit 0 when
done or nothing differs, 1 on an error, 2 on a usage error.
"""
import argparse
import hashlib
import os
import re
import sys
import urllib.parse

sys.path.append(os.path.dirname(os.path.abspath(__file__)))
sys.path.append(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import check_store_metadata  # noqa: E402
from play_upload import (DEFAULT_API_ROOT, DEFAULT_LANGUAGE, NOT_SENT_FOR_REVIEW, PACKAGE,  # noqa: E402
                         SENT_AUTOMATICALLY, UPLOAD_TIMEOUT, PlayError, access_token, api_urls, delete_edit,
                         https_or_local, send)

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LOCALES = tuple(check_store_metadata.LOCALES)
LISTING_FIELDS = {'title.txt': 'title', 'short_description.txt': 'shortDescription',
                  'full_description.txt': 'fullDescription'}
SCREENSHOT_TYPES = tuple(check_store_metadata.PLAY_SCREENSHOTS)
# The language's own file, which fastlane's layout allows, else branding/png's.
GRAPHICS = {'icon': ('icon.png', 'branding/png/play-icon-512.png'),
            'featureGraphic': ('featureGraphic.png', 'branding/png/feature-graphic-1024x500.png')}
IMAGE_TYPES = SCREENSHOT_TYPES + tuple(GRAPHICS)
PNG_SIGNATURE = b'\x89PNG\r\n\x1a\n'
MAX_SCREENSHOTS = 8
SCREENSHOT_BYTES = 8 * 1024 * 1024
ICON_BYTES = 1024 * 1024
FEATURE_GRAPHIC_BYTES = 15 * 1024 * 1024
DOCS = 'docs/releasing.md, section The workflow "Store listing"'
IN_REVIEW = re.compile(r'\bin review\b', re.IGNORECASE)
IN_REVIEW_REASON = 'CHANGES_ALREADY_IN_REVIEW'
NOT_SENT_FOR_REVIEW_HINT = (
    'Play takes this edit only without sending it for review, so nothing was committed. Send the changes waiting '
    'in the Play Console for review (Publishing overview) and re-run, or commit the listing unsent with '
    '--changes-not-sent-for-review (in the workflow "Store listing" the repository variable '
    f'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW=true) and send it for review there afterwards ({DOCS})')
SENT_AUTOMATICALLY_HINT = (
    'Play sends changes for review automatically again and takes this edit only without '
    '--changes-not-sent-for-review, so nothing was committed. Drop it (in the workflow "Store listing" delete the '
    f'repository variable VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW) and re-run ({DOCS})')
IN_REVIEW_HINT = (
    'Changes are in review on Google Play, which the listing never cancels, so nothing was committed. Run the '
    f'workflow "Store listing" again once the review is done ({DOCS})')


def parse_arguments(argv):
    parser = argparse.ArgumentParser(prog='tool/ci/play_listing.py',
                                     description='Uploads the Play store listing to Google Play.')
    parser.add_argument('--root', default=ROOT)
    parser.add_argument('--package', default='io.vikunja.app')
    parser.add_argument('--service-account-file')
    parser.add_argument('--api-root', default=DEFAULT_API_ROOT)
    parser.add_argument('--changes-not-sent-for-review', action='store_true')
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args(argv)

    if not os.path.isdir(args.root):
        parser.error(f'--root {args.root} is not a directory')
    args.root = os.path.abspath(args.root)
    if not PACKAGE.fullmatch(args.package):
        parser.error(f'--package {args.package!r} is not an application id')
    if not https_or_local(args.api_root):
        parser.error('--api-root must be an https URL (http only for 127.0.0.1 or localhost)')
    args.api_root = args.api_root.rstrip('/')
    if not args.dry_run and not args.service_account_file:
        parser.error('--service-account-file is required without --dry-run')
    return args


class Listing:
    """The listing of fastlane/metadata/android and branding/png: per language
    its texts and, per image type with files, its images in order, each a
    dict of path (from the root), data, sha256 and content_type."""

    def __init__(self, root):
        self.root = root
        self.directory = os.path.join(root, 'fastlane', 'metadata', 'android')
        self.errors = []
        self.texts = {}
        self.images = {}
        self.read = {}

    def add(self, message):
        if message not in self.errors:
            self.errors.append(message)

    def error(self, path, message):
        self.add(f'{os.path.relpath(path, self.root)}: {message}')

    def check(self):
        try:
            for message in check_store_metadata.Checker(self.root, strict=False).run():
                self.add(message)
        except (OSError, UnicodeDecodeError) as error:
            self.add(f'tool/check_store_metadata.py cannot read the listing: {error}')
        if os.path.isdir(self.directory):
            for entry in sorted(os.listdir(self.directory)):
                if entry not in LOCALES and not entry.startswith('.'):
                    self.error(os.path.join(self.directory, entry),
                               f'not a listing language, which are {", ".join(LOCALES)}')
        for language in LOCALES:
            self.check_language(language)
        return self.errors

    def check_language(self, language):
        directory = os.path.join(self.directory, language)
        self.texts[language] = {}
        for name, field in LISTING_FIELDS.items():
            try:
                self.texts[language][field] = check_store_metadata.read_value(os.path.join(directory, name))
            except (OSError, UnicodeDecodeError):
                pass  # The checker names it.
        images = self.images[language] = {}
        for image_type in SCREENSHOT_TYPES:
            folder = os.path.join(directory, 'images', image_type)
            if not os.path.isdir(folder):
                continue
            names = [name for name in sorted(os.listdir(folder)) if not name.startswith('.')]
            if not names:
                continue
            images[image_type] = [self.image(os.path.join(folder, name)) for name in names]
            for name, image in zip(names, images[image_type]):
                if image and len(image['data']) > SCREENSHOT_BYTES:
                    self.error(os.path.join(folder, name), f'{len(image["data"])} bytes, Play takes '
                                                           f'{SCREENSHOT_BYTES} bytes at most for a screenshot')
        phones = len(images.get('phoneScreenshots', []))
        if not check_store_metadata.PLAY_MIN_PHONE <= phones <= MAX_SCREENSHOTS:
            self.error(os.path.join(directory, 'images', 'phoneScreenshots'),
                       f'{phones} phone screenshots, Play needs {check_store_metadata.PLAY_MIN_PHONE} to '
                       f'{MAX_SCREENSHOTS}')
        for image_type, (own, shared) in GRAPHICS.items():
            path = os.path.join(directory, 'images', own)
            if not os.path.isfile(path):
                path = os.path.join(self.root, shared)
            if not os.path.isfile(path):
                self.add(f'{language} has no {image_type}, which Play needs: neither '
                         f'{os.path.relpath(os.path.join(directory, "images", own), self.root)} nor {shared} exists')
                continue
            image = self.image(path)
            if image:
                self.check_graphic(path, image_type, image)
                images[image_type] = [image]

    def check_graphic(self, path, image_type, image):
        width, height, alpha = image['size']
        found = (f'a {width}x{height} {"PNG" if image["content_type"] == "image/png" else "JPEG"} '
                 f'{"with" if alpha else "without"} alpha')
        if image_type == 'icon':
            if image['content_type'] != 'image/png' or (width, height) != (512, 512) or not alpha:
                self.error(path, f'{found}: the icon must be a 512x512 PNG with alpha')
            limit = ICON_BYTES
        else:
            if (width, height) != (1024, 500) or alpha:
                self.error(path, f'{found}: the feature graphic must be a 1024x500 PNG or JPEG without alpha')
            limit = FEATURE_GRAPHIC_BYTES
        if len(image['data']) > limit:
            self.error(path, f'{len(image["data"])} bytes, Play takes {limit} bytes at most for the {image_type}')

    def image(self, path):
        if path in self.read:
            return self.read[path]
        image = None
        try:
            with open(path, 'rb') as f:
                data = f.read()
            size = check_store_metadata.png_or_jpeg_size(path)
        except OSError as error:
            self.error(path, f'cannot read it: {error.strerror}')
        except check_store_metadata.MetadataError as error:
            self.error(path, str(error))
        else:
            image = {'path': os.path.relpath(path, self.root), 'data': data, 'size': size,
                     'sha256': hashlib.sha256(data).hexdigest(),
                     'content_type': 'image/png' if data.startswith(PNG_SIGNATURE) else 'image/jpeg'}
        self.read[path] = image
        return image


def commit_query(args):
    query = '?changesInReviewBehavior=ERROR_IF_IN_REVIEW'
    return query + ('&changesNotSentForReview=true' if args.changes_not_sent_for_review else '')


def print_dry_run(args, listing):
    base, upload = api_urls(args)
    edit = f'{base}/edits/<edit>'
    print('Would get an access token for the service account (JWT bearer grant, scope androidpublisher) '
          'from its token_uri')
    print(f'Would POST {base}/edits (edits.insert)')
    print(f'Would GET {edit}/details (edits.details.get) and warn unless its defaultLanguage is {DEFAULT_LANGUAGE}')
    for language in LOCALES:
        url = f'{edit}/listings/{language}'
        texts = ', '.join(f'{field} {len(value)} characters' for field, value in listing.texts[language].items())
        print(f"Would GET {url} (listings.get) and, unless Play has these texts, PUT them with Play's video "
              f'(listings.update): {texts}')
        for image_type in IMAGE_TYPES:
            images = listing.images[language].get(image_type)
            if not images:
                print(f'Would GET {url}/{image_type} (images.list) and warn if Play has any: the repository has none')
                continue
            these = 'this one' if len(images) == 1 else f'these {len(images)} in this order'
            files = ', '.join(f'{image["path"]} ({len(image["data"])} bytes)' for image in images)
            print(f'Would GET {url}/{image_type} (images.list) and, unless Play has {these}, DELETE them '
                  f'(images.deleteall) and POST each in turn to '
                  f'{upload}/edits/<edit>/listings/{language}/{image_type}?uploadType=media (images.upload): {files}')
    unsent = ', which does not send the changes for review' if args.changes_not_sent_for_review else ''
    print(f'Would POST {edit}:commit{commit_query(args)} (edits.commit){unsent} if anything differs, '
          f'else DELETE {edit} (edits.delete)')


def image_hashes(answer):
    images = answer.get('images', [])
    if not isinstance(images, list) or not all(isinstance(image, dict) for image in images):
        raise PlayError('images.list answered no list of images')
    return [image.get('sha256') for image in images]


def sync_texts(language, texts, listing_url, token):
    """Sends the texts unless Play has them; returns the fields that differed."""
    remote = send('GET', listing_url, 'listings.get', token=token, missing_ok=True) or {}
    fields = [field for field, value in texts.items() if remote.get(field) != value]
    if fields:
        body = {'language': language, **texts}
        if remote.get('video'):
            body['video'] = remote['video']
        print(f'Sending the texts of {language}: {", ".join(fields)} differ')
        send('PUT', listing_url, 'listings.update', token=token, body=body)
    return fields


def sync_images(language, images, listing_url, upload_url, token):
    """Replaces each image type whose files Play does not have in this order;
    returns the types replaced."""
    replaced = []
    for image_type in IMAGE_TYPES:
        files = images.get(image_type, [])
        remote = image_hashes(send('GET', f'{listing_url}/{image_type}', 'images.list', token=token))
        if not files:
            if remote:
                print(f'warning: Google Play has {len(remote)} {image_type} of {language} that the repository has '
                      'none of; they stay: remove them in the Play Console if they are outdated', file=sys.stderr)
            continue
        if remote == [image['sha256'] for image in files]:
            continue
        print(f'Uploading the {image_type} of {language}: {", ".join(image["path"] for image in files)}')
        send('DELETE', f'{listing_url}/{image_type}', 'images.deleteall', token=token)
        for image in files:
            answer = send('POST', f'{upload_url}/{image_type}?uploadType=media', 'images.upload', token=token,
                          data=image['data'], content_type=image['content_type'], timeout=UPLOAD_TIMEOUT)
            uploaded = answer.get('image') if isinstance(answer.get('image'), dict) else {}
            if uploaded.get('sha256') != image['sha256']:
                raise PlayError(f'images.upload answered sha256 {uploaded.get("sha256")} for {image["path"]}, '
                                f'which has {image["sha256"]}: Play changed the image, so every run would upload '
                                'it again')
        replaced.append(image_type)
    return replaced


def publish(args, listing):
    token = access_token(args.service_account_file)
    base, upload = api_urls(args)
    edit = send('POST', f'{base}/edits', 'edits.insert', token=token, body={})
    edit_id = edit.get('id')
    if not isinstance(edit_id, str) or not edit_id:
        raise PlayError('edits.insert answered without an edit id')
    edit_path = f'/edits/{urllib.parse.quote(edit_id, safe="")}'
    edit_url = base + edit_path
    changes = {}
    try:
        default = send('GET', f'{edit_url}/details', 'edits.details.get', token=token).get('defaultLanguage')
        if default != DEFAULT_LANGUAGE:
            print(f'warning: the default language of the listing on Google Play is {default or "unset"}; it should '
                  f'be {DEFAULT_LANGUAGE}: change it in the Play Console (docs/store-listing.md)', file=sys.stderr)
        for language in LOCALES:
            listing_path = f'/listings/{urllib.parse.quote(language, safe="")}'
            fields = sync_texts(language, listing.texts[language], edit_url + listing_path, token)
            replaced = sync_images(language, listing.images[language], edit_url + listing_path,
                                   upload + edit_path + listing_path, token)
            changes[language] = ([f'texts ({", ".join(fields)})'] if fields else []) + replaced
        if not any(changes.values()):
            delete_edit(edit_url, token)
            print('The listing on Google Play already matches the repository: nothing was sent')
            return 0
        try:
            send('POST', f'{edit_url}:commit{commit_query(args)}', 'edits.commit', token=token)
        except PlayError as error:
            pattern, hint = ((SENT_AUTOMATICALLY, SENT_AUTOMATICALLY_HINT) if args.changes_not_sent_for_review
                             else (NOT_SENT_FOR_REVIEW, NOT_SENT_FOR_REVIEW_HINT))
            if error.status == 400 and pattern.search(error.detail):
                raise PlayError(f'{error}\n{hint}') from None
            if error.status == 400 and (IN_REVIEW_REASON in error.reasons or IN_REVIEW.search(error.detail)):
                raise PlayError(f'{error}\n{IN_REVIEW_HINT}') from None
            raise
    except PlayError:
        delete_edit(edit_url, token)
        raise
    unsent = ', without sending it for review' if args.changes_not_sent_for_review else ''
    print(f'Committed the store listing of {args.package} on Google Play{unsent}:')
    for language, changed in changes.items():
        print(f'  {language}: {", ".join(changed) if changed else "unchanged"}')
    if args.changes_not_sent_for_review:
        reminder = 'send the store listing for review in the Play Console (Publishing overview)'
        print(f'warning: {reminder}', file=sys.stderr)
        if os.environ.get('GITHUB_ACTIONS') == 'true':
            print(f'::warning title=Not sent for review on Google Play::{reminder}')
    return 0


def main(argv):
    args = parse_arguments(argv)
    listing = Listing(args.root)
    errors = listing.check()
    if errors:
        for message in errors:
            print(f'error: {message}', file=sys.stderr)
        return 1
    try:
        if args.dry_run:
            print_dry_run(args, listing)
            return 0
        return publish(args, listing)
    except PlayError as error:
        print(f'error: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
