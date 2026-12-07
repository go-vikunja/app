import 'package:flutter/widgets.dart';

/// [style] as [Text] draws it: bold under the platform's Bold Text, so that
/// a [TextPainter] measures what is drawn.
TextStyle drawnTextStyle(BuildContext context, TextStyle style) =>
    MediaQuery.boldTextOf(context)
    ? style.merge(const TextStyle(fontWeight: FontWeight.bold))
    : style;

/// [text] as a [Text] where its longest word fits [maxWidth]; otherwise
/// scaled down only until that word fits, so that no word breaks inside
/// (decision log: Accessibility, 1.4.4).
Widget wholeWordsText(
  BuildContext context,
  String text, {
  required double maxWidth,
  TextStyle? style,
  TextAlign? textAlign,
}) {
  final shown = Text(text, style: style, textAlign: textAlign);
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: drawnTextStyle(
        context,
        DefaultTextStyle.of(context).style.merge(style),
      ),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout();
  final longestWord = painter.minIntrinsicWidth.ceilToDouble();
  painter.dispose();
  if (longestWord <= maxWidth) return shown;
  return FittedBox(
    fit: BoxFit.scaleDown,
    child: SizedBox(width: longestWord, child: shown),
  );
}
