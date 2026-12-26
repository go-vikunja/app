import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/core/repositories/list_preferences.dart';

/// The day columns of a timeline: one per day of [range], each [dayWidth]
/// wide.
@immutable
final class TimelineDays {
  const new({required this.range, required this.dayWidth});

  /// What the zoom buttons step through, from
  /// [TimelinePreferences.minDayWidth] to [TimelinePreferences.maxDayWidth].
  static const zoomSteps = [20.0, 24.0, 30.0, 36.0, 44.0, 54.0, 64.0, 72.0];

  final GanttRange range;
  final double dayWidth;

  int get count => range.dayCount;

  double get width => count * dayWidth;

  CalendarDate dayAt(int index) => range.dayAt(index);

  /// May be outside 0 ..< [count].
  int indexOf(CalendarDate day) => day.daysSince(range.from);

  double xOf(int index) => index * dayWidth;

  /// The columns at least partly inside [left] ..< [right], clamped.
  (int, int) visible(double left, double right) => (
    (left / dayWidth).floor().clamp(0, count),
    (right / dayWidth).ceil().clamp(0, count),
  );

  static double clampWidth(double width) => width.clamp(
    TimelinePreferences.minDayWidth,
    TimelinePreferences.maxDayWidth,
  );

  static double? zoomedIn(double width) =>
      zoomSteps.where((step) => step > width + 0.5).firstOrNull;

  static double? zoomedOut(double width) =>
      zoomSteps.reversed.where((step) => step < width - 0.5).firstOrNull;

  @override
  bool operator ==(Object other) =>
      other is TimelineDays &&
      other.range == range &&
      other.dayWidth == dayWidth;

  @override
  int get hashCode => Object.hash(range, dayWidth);
}

/// What [controller] shows of [days] in a chart [viewportWidth] wide.
///
/// Also while a turned window or a zoom is built, before its layout: only
/// that gives the position its new sizes and brings an offset outside them
/// back, and it tells no listener.
(double, double) visibleWindow(
  ScrollController controller, {
  required TimelineDays days,
  required double viewportWidth,
}) {
  var left = 0.0;
  if (controller.hasClients && controller.positions.length == 1) {
    final position = controller.position;
    if (position.hasContentDimensions && position.hasPixels) {
      left = position.pixels;
      final end = math.max<double>(days.width - viewportWidth, 0);
      if (position.maxScrollExtent != end) left = left.clamp(0, end);
    }
  }
  return (left, left + viewportWidth);
}
