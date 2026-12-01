#!/usr/bin/env python3
"""Checks that the 64-bit native libraries of an APK or app bundle load on
devices with 16 KB memory pages: every LOAD segment of each .so under
lib/arm64-v8a or lib/x86_64 (base/lib/... in a bundle) must be aligned to at
least 16 KB. zipalign -c -P 16 checks only where a library starts inside the
archive, not how it was linked. 32-bit libraries are left out, as 16 KB pages
concern 64-bit devices only.

Usage: python3 -I tool/ci/elf_alignment.py <apk or aab> [abi...]
  Each abi named that has 64 bits must have at least one library.
"""
import re
import struct
import sys
import zipfile

PAGE = 0x4000
ABIS = ('arm64-v8a', 'x86_64')
LIBRARY = re.compile(r'^(?:base/)?lib/(?P<abi>[^/]+)/[^/]+\.so$')
PT_LOAD = 1


class AlignmentError(Exception):
    pass


def load_alignments(data):
    """The p_align of each LOAD segment of a little-endian ELF64 file."""
    if len(data) < 64 or data[:4] != b'\x7fELF':
        raise AlignmentError('not an ELF file')
    if data[4] != 2 or data[5] != 1:
        raise AlignmentError('not a little-endian 64-bit ELF file')
    phoff, = struct.unpack_from('<Q', data, 0x20)
    phentsize, phnum = struct.unpack_from('<HH', data, 0x36)
    if phentsize < 56 or phoff + phentsize * phnum > len(data):
        raise AlignmentError('its program headers are cut off')
    alignments = []
    for index in range(phnum):
        offset = phoff + index * phentsize
        kind, = struct.unpack_from('<I', data, offset)
        if kind == PT_LOAD:
            alignments.append(struct.unpack_from('<Q', data, offset + 48)[0])
    if not alignments:
        raise AlignmentError('no LOAD segment')
    return alignments


def check(path, abis=()):
    """The libraries checked, or AlignmentError naming each one that fails."""
    problems, found = [], {}
    with zipfile.ZipFile(path) as archive:
        for name in archive.namelist():
            match = LIBRARY.match(name)
            if not match or match['abi'] not in ABIS:
                continue
            found.setdefault(match['abi'], []).append(name)
            try:
                alignment = min(load_alignments(archive.read(name)))
            except AlignmentError as error:
                problems.append(f'{name}: {error}')
                continue
            if alignment < PAGE:
                problems.append(f'{name}: a LOAD segment aligned to {alignment:#x}, 16 KB pages need {PAGE:#x}')
    for abi in abis:
        if abi in ABIS and abi not in found:
            problems.append(f'no library for {abi}')
    if problems:
        raise AlignmentError('; '.join(problems))
    return sorted(name for names in found.values() for name in names)


def main(argv):
    if not argv or argv[0].startswith('-'):
        print(__doc__.split('\n\n')[1], file=sys.stderr)
        return 2
    try:
        checked = check(argv[0], argv[1:])
    except (AlignmentError, OSError, zipfile.BadZipFile) as error:
        print(f'error: {argv[0]}: {error}', file=sys.stderr)
        return 1
    print(f'{argv[0]}: {len(checked)} 64-bit native libraries aligned for 16 KB pages')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
