"""Tests tool/ci/elf_alignment.py on archives with hand-built ELF files."""
import contextlib
import importlib.util
import io
import os
import shutil
import struct
import tempfile
import unittest
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
_spec = importlib.util.spec_from_file_location('elf_alignment', os.path.join(ROOT, 'tool/ci/elf_alignment.py'))
elf_alignment = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(elf_alignment)

PT_DYNAMIC = 2


def elf64(*segments):
    """A little-endian ELF64 shared object with only a header and program
    headers; each segment is a LOAD segment's alignment, or (type, alignment)."""
    segments = [segment if isinstance(segment, tuple) else (1, segment) for segment in segments]
    header = bytearray(64)
    header[:6] = b'\x7fELF\x02\x01'
    struct.pack_into('<HHI', header, 16, 3, 183, 1)
    struct.pack_into('<Q', header, 0x20, 64)
    struct.pack_into('<HHH', header, 0x34, 64, 56, len(segments))
    programs = b''.join(struct.pack('<IIQQQQQQ', kind, 5, 0, 0, 0, 0x1000, 0x1000, align)
                        for kind, align in segments)
    return bytes(header) + programs


class ElfAlignmentTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)

    def archive(self, files, name='app.apk'):
        path = os.path.join(self.tmp, name)
        with zipfile.ZipFile(path, 'w') as archive:
            for entry, content in files.items():
                archive.writestr(entry, content)
        return path

    def errors(self, files, *abis):
        with self.assertRaises(elf_alignment.AlignmentError) as raised:
            elf_alignment.check(self.archive(files), abis)
        return str(raised.exception)

    def test_16_and_64_kb_pass(self):
        path = self.archive({'lib/arm64-v8a/libapp.so': elf64(0x10000, 0x10000),
                             'lib/x86_64/libapp.so': elf64(0x4000, (PT_DYNAMIC, 8)),
                             'classes.dex': b'dex'})
        self.assertEqual(elf_alignment.check(path, ('arm64-v8a', 'x86_64')),
                         ['lib/arm64-v8a/libapp.so', 'lib/x86_64/libapp.so'])

    def test_a_4_kb_segment_fails_naming_the_library(self):
        message = self.errors({'lib/arm64-v8a/libgood.so': elf64(0x4000),
                               'lib/arm64-v8a/libold.so': elf64(0x4000, 0x1000),
                               'lib/x86_64/libold.so': elf64(0x1000)})
        self.assertEqual(message, 'lib/arm64-v8a/libold.so: a LOAD segment aligned to 0x1000, 16 KB pages need '
                                  '0x4000; lib/x86_64/libold.so: a LOAD segment aligned to 0x1000, 16 KB pages need '
                                  '0x4000')

    def test_32_bit_libraries_are_left_out(self):
        path = self.archive({'lib/armeabi-v7a/libapp.so': b'\x7fELF\x01\x01' + bytes(58),
                             'lib/x86/libapp.so': b'not even ELF'})
        self.assertEqual(elf_alignment.check(path, ('armeabi-v7a',)), [])

    def test_what_is_no_64_bit_elf_file_fails(self):
        for content, reason in [(b'\x7fELF' + b'arm64-v8a' * 64, 'not a little-endian 64-bit ELF file'),
                                (b'PK\x03\x04' + bytes(80), 'not an ELF file'),
                                (elf64(0x4000)[:80], 'its program headers are cut off'),
                                (elf64((PT_DYNAMIC, 0x4000)), 'no LOAD segment')]:
            with self.subTest(reason):
                self.assertEqual(self.errors({'lib/arm64-v8a/libapp.so': content}),
                                 f'lib/arm64-v8a/libapp.so: {reason}')

    def test_a_bundle_s_libraries_are_checked(self):
        self.assertIn('base/lib/x86_64/libapp.so: a LOAD segment aligned to 0x1000',
                      self.errors({'base/lib/x86_64/libapp.so': elf64(0x1000),
                                   'base/manifest/AndroidManifest.xml': b'bundle'}))

    def test_an_abi_named_needs_a_library(self):
        self.assertEqual(self.errors({'lib/arm64-v8a/libapp.so': elf64(0x4000)}, 'arm64-v8a', 'x86_64'),
                         'no library for x86_64')

    def test_main(self):
        good = self.archive({'lib/arm64-v8a/libapp.so': elf64(0x4000)}, 'good.apk')
        bad = self.archive({'lib/arm64-v8a/libapp.so': elf64(0x1000)}, 'bad.apk')
        for argv, status, expected in [([good, 'arm64-v8a'], 0, '1 64-bit native libraries aligned for 16 KB pages'),
                                       ([bad], 1, 'lib/arm64-v8a/libapp.so: a LOAD segment aligned to 0x1000'),
                                       ([os.path.join(self.tmp, 'missing.apk')], 1, 'error: '),
                                       ([], 2, 'Usage: python3 -I tool/ci/elf_alignment.py')]:
            with self.subTest(argv=argv):
                out, err = io.StringIO(), io.StringIO()
                with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    self.assertEqual(elf_alignment.main(argv), status)
                self.assertIn(expected, out.getvalue() + err.getvalue())


if __name__ == '__main__':
    unittest.main()
