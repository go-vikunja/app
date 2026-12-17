import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart';

void main(List<String> args) {
  final raw = decodePng(File(args.first).readAsBytesSync())!;
  final rgb = raw.convert(numChannels: 3, format: Format.uint8);
  File(args.last).writeAsBytesSync(encodePng(rgb));
  // Ignore the status bar when comparing screens.
  final below = Uint8List.sublistView(
    rgb.toUint8List(),
    (rgb.height ~/ 10) * rgb.width * 3,
  );
  stdout.write('${rgb.width}x${rgb.height} ${sha256.convert(below)}');
}
