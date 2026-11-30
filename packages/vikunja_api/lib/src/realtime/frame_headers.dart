import 'dart:math';
import 'dart:typed_data';

/// Follows the frame headers of what the server sends (RFC 6455 section
/// 5.2) and adds up the lengths of each message's data frames, holding no
/// payload. Compression is off, so a frame's length is what dart:io holds.
final class FrameHeaders {
  new(this.maxMessageBytes);

  final int maxMessageBytes;
  final _header = Uint8List(14);
  var _headerRead = 0;
  var _headerLength = 2;
  var _payloadLeft = 0;
  var _messageBytes = 0;
  var _over = false;

  /// How much of [chunk] may pass: all of it, or what comes before the
  /// header of the data frame that takes its message past
  /// [maxMessageBytes], and from then on nothing.
  int allowed(Uint8List chunk) {
    if (_over) return 0;
    var frameStart = 0;
    var at = 0;
    while (at < chunk.length) {
      if (_payloadLeft > 0) {
        final skipped = min(_payloadLeft, chunk.length - at);
        _payloadLeft -= skipped;
        at += skipped;
        continue;
      }
      if (_headerRead == 0) frameStart = at;
      _header[_headerRead++] = chunk[at++];
      if (_headerRead == 2) {
        final lengthBytes = switch (_header[1] & 0x7f) {
          126 => 2,
          127 => 8,
          _ => 0,
        };
        final maskBytes = (_header[1] & 0x80) == 0 ? 0 : 4;
        _headerLength = 2 + lengthBytes + maskBytes;
      }
      if (_headerRead < _headerLength) continue;
      _headerRead = 0;
      final length = _payloadLength();
      final isControl = (_header[0] & 0x08) != 0;
      if (!isControl) {
        _messageBytes += length;
        if (_messageBytes > maxMessageBytes) {
          _over = true;
          return frameStart;
        }
        if ((_header[0] & 0x80) != 0) _messageBytes = 0;
      }
      _payloadLeft = length;
    }
    return chunk.length;
  }

  // Stops once past the cap, as reading on could overflow a 64-bit length:
  // a data frame that long ends the socket, and dart:io refuses a control
  // frame longer than 125 bytes.
  int _payloadLength() {
    final short = _header[1] & 0x7f;
    if (short < 126) return short;
    var length = 0;
    for (var i = 2; i < (short == 126 ? 4 : 10); i++) {
      length = length * 256 + _header[i];
      if (length > maxMessageBytes) return length;
    }
    return length;
  }
}
