import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show Matrix4;

/// The server keeps avatars at most this many pixels wide.
const avatarMaxSide = 1024;

/// A picture far larger than any avatar is decoded smaller, which keeps a
/// camera photo's memory in bounds and still leaves room to zoom in.
const _maxDecodedSide = 4096;

/// [bytes] decoded with the photo's orientation applied, at most 4096
/// pixels on its longer side; throws when it is no picture this device can
/// decode.
Future<ui.Image> decodeAvatarSource(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final longer = math.max(width, height);
      if (longer <= _maxDecodedSide) return const ui.TargetImageSize();
      final scale = _maxDecodedSide / longer;
      return ui.TargetImageSize(
        width: math.max(1, (width * scale).round()),
        height: math.max(1, (height * scale).round()),
      );
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// The part of a [imageWidth] × [imageHeight] picture a square viewport of
/// [viewportSide] shows, when the picture covers the viewport at scale 1
/// and [transform] is the viewer's pan and zoom; in the picture's pixels.
ui.Rect cropInViewport({
  required Matrix4 transform,
  required double viewportSide,
  required int imageWidth,
  required int imageHeight,
}) {
  final cover = viewportSide / math.min(imageWidth, imageHeight);
  final zoom = transform.getMaxScaleOnAxis();
  final translation = transform.getTranslation();
  final scale = cover * zoom;
  final side = math.min(
    viewportSide / scale,
    math.min(imageWidth, imageHeight).toDouble(),
  );
  final left = (-translation.x / scale).clamp(0, imageWidth - side).toDouble();
  final top = (-translation.y / scale).clamp(0, imageHeight - side).toDouble();
  return ui.Rect.fromLTWH(left, top, side, side);
}

/// How far the viewer zooms in on a [imageWidth] × [imageHeight] picture:
/// until 128 of its pixels fill the square, at most 8 times, and not at all
/// for a smaller picture.
double avatarMaxZoom(int imageWidth, int imageHeight) => math
    .max(1, math.min(8, math.min(imageWidth, imageHeight) / 128))
    .toDouble();

/// [transform] zoomed by [factor] about the viewport's centre, at a scale
/// from 1 to [maxScale], then moved as far as needed for the picture to
/// cover the viewport again; for the picture and viewport of
/// [cropInViewport].
Matrix4 zoomCrop(
  Matrix4 transform, {
  required double factor,
  required double maxScale,
  required double viewportSide,
  required int imageWidth,
  required int imageHeight,
}) {
  final scale = transform.getMaxScaleOnAxis();
  final zoomed = (scale * factor).clamp(1, math.max(1, maxScale)).toDouble();
  final translation = transform.getTranslation();
  final centre = viewportSide / 2;
  return _covering(
    scale: zoomed,
    dx: centre - (centre - translation.x) / scale * zoomed,
    dy: centre - (centre - translation.y) / scale * zoomed,
    viewportSide: viewportSide,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
}

/// [transform] moved by [by], as far as the picture still covers the
/// viewport; for the picture and viewport of [cropInViewport].
Matrix4 panCrop(
  Matrix4 transform, {
  required ui.Offset by,
  required double viewportSide,
  required int imageWidth,
  required int imageHeight,
}) {
  final translation = transform.getTranslation();
  return _covering(
    scale: transform.getMaxScaleOnAxis(),
    dx: translation.x + by.dx,
    dy: translation.y + by.dy,
    viewportSide: viewportSide,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
}

Matrix4 _covering({
  required double scale,
  required double dx,
  required double dy,
  required double viewportSide,
  required int imageWidth,
  required int imageHeight,
}) {
  final laidOut = viewportSide / math.min(imageWidth, imageHeight) * scale;
  double within(double offset, int length) =>
      offset.clamp(math.min(0, viewportSide - length * laidOut), 0).toDouble();
  return Matrix4.diagonal3Values(scale, scale, scale)
    ..setTranslationRaw(within(dx, imageWidth), within(dy, imageHeight), 0);
}

/// [crop] of [image] as a PNG of at most [avatarMaxSide] pixels a side,
/// what the web uploads too.
Future<Uint8List> encodeSquareAvatar(ui.Image image, ui.Rect crop) async {
  final side = math.max(1, math.min(crop.width.round(), avatarMaxSide));
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    crop,
    ui.Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  final square = await picture.toImage(side, side);
  picture.dispose();
  try {
    final data = await square.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('The avatar could not be encoded');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    square.dispose();
  }
}
