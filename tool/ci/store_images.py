"""Only the expected PNG files may leave the capture jobs."""
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.append(str(ROOT / 'tool'))
from check_store_metadata import LOCALES, PLAY_MOTIFS, png_or_jpeg_size

# App Store Connect keeps the API names of the original display classes.
DISPLAYS = {(1320, 2868): 'APP_IPHONE_67', (1206, 2622): 'APP_IPHONE_61',
            (2064, 2752): 'APP_IPAD_PRO_3GEN_129'}
PLAY = {(1080, 1920): 'phoneScreenshots', (2560, 1440): 'tenInchScreenshots'}


def expected(platform):
    for locale in LOCALES:
        for width, height in DISPLAYS if platform == 'ios' else PLAY:
            if platform == 'ios':
                directory = Path('fastlane/screenshots') / locale
                suffix = f'-{width}x{height}'
                kind = 'tenInchScreenshots' if width == 2064 else 'phoneScreenshots'
            else:
                kind = PLAY[width, height]
                directory = Path('fastlane/metadata/android') / locale / 'images' / kind
                suffix = ''
            for i, motif in enumerate(PLAY_MOTIFS[kind], 1):
                if motif != 'widget':
                    yield directory / f'{i:02}-{motif}{suffix}.png', (width, height)


def validate(path, size):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 10 * 1024 * 1024:
        raise ValueError(f'{path}: expected a screenshot up to 10 MiB')
    with path.open('rb') as image:
        if image.read(8) != b'\x89PNG\r\n\x1a\n' or png_or_jpeg_size(path) != (*size, False):
            raise ValueError(f'{path}: expected a {size} PNG without alpha')


def stage(root):
    copies = []
    for platform in ('ios', 'android'):
        source = root / 'build/screens' / platform
        for relative, size in expected(platform):
            image = source / relative
            if not image.resolve().is_relative_to(source.resolve()):
                raise ValueError(f'{image}: outside the artifact')
            validate(image, size)
            copies.append((image, root / relative))
    for image, destination in copies:
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(image, destination)


if __name__ == '__main__':
    stage(ROOT)
