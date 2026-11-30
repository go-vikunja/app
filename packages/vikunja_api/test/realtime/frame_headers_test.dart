import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_api/src/realtime/frame_headers.dart';

const _text = 0x1;
const _continuation = 0x0;
const _ping = 0x9;
const _maxBytes = 300;

/// A server's frame header: the shortest length encoding unless [wide]
/// asks for the 64-bit one; a negative [length] sets every length bit.
List<int> _header(
  int opcode,
  int length, {
  bool fin = true,
  bool wide = false,
  bool masked = false,
}) {
  final first = (fin ? 0x80 : 0) | opcode;
  final mask = masked ? 0x80 : 0;
  return [
    if (!wide && length >= 0 && length < 126) ...[first, mask | length],
    if (!wide && length >= 126 && length < 0x10000) ...[
      first,
      mask | 126,
      length >> 8,
      length & 0xff,
    ],
    if (wide || length < 0 || length >= 0x10000) ...[
      first,
      mask | 127,
      for (var shift = 56; shift >= 0; shift -= 8) (length >> shift) & 0xff,
    ],
    if (masked) ...[1, 2, 3, 4],
  ];
}

List<int> _frame(
  int opcode,
  int length, {
  bool fin = true,
  bool wide = false,
  bool masked = false,
}) => [
  ..._header(opcode, length, fin: fin, wide: wide, masked: masked),
  ...List.filled(length, 0x61),
];

/// How much of [bytes] passes when they arrive [chunkSize] at a time.
int _passing(List<int> bytes, int chunkSize) {
  final headers = FrameHeaders(_maxBytes);
  var passed = 0;
  for (var start = 0; start < bytes.length; start += chunkSize) {
    final chunk = Uint8List.fromList(
      bytes.sublist(start, min(start + chunkSize, bytes.length)),
    );
    final allowed = headers.allowed(chunk);
    passed += allowed;
    if (allowed < chunk.length) break;
  }
  return passed;
}

const List<int> _chunkSizes = [1, 2, 3, 7, 64, 1 << 20];

void main() {
  test('messages up to the cap pass whole however the bytes arrive: each '
      'message counts from zero, and control frames inside one count for '
      'nothing', () {
    final bytes = [
      ..._frame(_text, _maxBytes),
      ..._frame(_text, 150, fin: false),
      ..._frame(_ping, 125),
      ..._frame(_continuation, 150),
      ..._frame(_text, _maxBytes, wide: true),
      ..._frame(_text, _maxBytes, masked: true),
      ..._frame(_text, 2),
    ];

    for (final chunkSize in _chunkSizes) {
      expect(_passing(bytes, chunkSize), bytes.length, reason: '$chunkSize');
    }
  });

  for (final (name, before, header) in [
    ('one frame', _frame(_text, 2), _header(_text, _maxBytes + 1)),
    ('a 64-bit length', _frame(_text, 2), _header(_text, 1 << 40, wide: true)),
    (
      'a 64-bit length with its top bit set',
      _frame(_text, 2),
      _header(_text, -1, wide: true),
    ),
    (
      'the frame of several that passes the cap',
      [
        ..._frame(_text, 200, fin: false),
        ..._frame(_ping, 4),
        ..._frame(_continuation, 100, fin: false),
      ],
      _header(_continuation, 1, fin: false),
    ),
  ]) {
    test('$name past the cap: what comes before its header passes, none of '
        'its payload and nothing after it', () {
      final bytes = [...before, ...header, ...List.filled(2000, 0x61)];

      for (final chunkSize in _chunkSizes) {
        expect(
          _passing(bytes, chunkSize),
          inInclusiveRange(before.length, before.length + header.length - 1),
          reason: '$chunkSize',
        );
      }
      expect(_passing(bytes, bytes.length), before.length);
    });
  }

  test('after a frame past the cap, no later chunk passes', () {
    final headers = FrameHeaders(_maxBytes);

    expect(
      headers.allowed(Uint8List.fromList(_header(_text, _maxBytes + 1))),
      0,
    );
    expect(headers.allowed(Uint8List.fromList(_frame(_text, 2))), 0);
  });
}
