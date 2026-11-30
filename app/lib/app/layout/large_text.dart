import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Whether the text shows at 1.5 times its size or more, measured at body
/// size so that Android 14's nonlinear scaling counts its 150 % step: from
/// here a few layouts give the text the room of their decorations.
bool largeTextOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(_bodySize) >= _bodySize * 1.5;

const _bodySize = 14.0;

/// The height of a text tab: Flutter's fixed 46 dp until its label's line
/// needs more, from iOS's AX3 on, as Flutter fades out a taller label. The
/// line is Material 3's `titleSmall`, the label of every tab bar, as the
/// theme sets no tab bar style; the margin keeps Android's 200 % at 46 dp.
double textTabHeight(TextScaler textScaler) => math.max(
  _tabHeight,
  (textScaler.scale(_tabLabelSize) * _tabLabelHeight).ceilToDouble() + 4,
);

/// [textTabHeight] with the tab bar's 2 dp indicator below the tabs.
double textTabBarHeight(TextScaler textScaler) =>
    textTabHeight(textScaler) + _tabIndicatorWeight;

const _tabHeight = 46.0;
const _tabLabelSize = 14.0;
const _tabLabelHeight = 1.43;
const _tabIndicatorWeight = 2.0;
