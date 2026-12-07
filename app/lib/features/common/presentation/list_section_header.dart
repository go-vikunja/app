import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/features/common/presentation/drawn_text_style.dart';

/// A section's title in the primary colour (or [color], e.g. the error
/// colour for overdue tasks), with [count] or [trailing] (e.g.
/// `Text('1 of 3 done')`, styled small and muted, or a "See all" text
/// button) at its end where it fits there on one line beside the title's
/// longest word, else at the start of a line of its own below the title,
/// so that no word breaks inside, as in large text. An [action] (a text
/// button) follows the count; it goes to a line of its own below the title
/// when both do not fit. A title whose longest word is wider than the line
/// shrinks until that word fits it (decision log: Accessibility, 1.4.4).
/// Screen readers hear the count with the heading, as [countLabel] where it
/// is given.
class ListSectionHeader extends StatelessWidget {
  const new({
    required this.title,
    this.count,
    this.countLabel,
    this.trailing,
    this.action,
    this.color,
    this.padding = const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 0),
    super.key,
  });

  final String title;
  final int? count;

  /// What screen readers hear for [count], with its unit ("1 task");
  /// without it, the bare number.
  final String? countLabel;
  final Widget? trailing;
  final Widget? action;
  final Color? color;
  final EdgeInsetsGeometry padding;

  /// The most of the header's width [trailing] takes beside the title; a
  /// longer one goes below it.
  static const _trailingShare = 0.4;

  static const _minHeight = 32.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final title = _title(
        context,
        lineWidth: constraints.maxWidth - padding.horizontal,
      );
      if (action case final action?) {
        return _withAction(context, title, action);
      }
      final theme = Theme.of(context);
      final trailing =
          this.trailing ??
          (count == null
              ? null
              : Text('${count!}', semanticsLabel: countLabel));
      return Padding(
        padding: padding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minHeight),
          child: Semantics(
            header: true,
            headingLevel: 2,
            child: _TitleAndTrailing(
              trailingMaxWidth: constraints.maxWidth * _trailingShare,
              title: title,
              trailing: trailing == null
                  ? null
                  : DefaultTextStyle.merge(
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.start,
                      child: trailing,
                    ),
            ),
          ),
        ),
      );
    },
  );

  Widget _title(BuildContext context, {required double lineWidth}) {
    final theme = Theme.of(context);
    return wholeWordsText(
      context,
      title,
      maxWidth: lineWidth,
      style: theme.textTheme.titleSmall?.copyWith(
        color: color ?? theme.colorScheme.primary,
      ),
    );
  }

  /// The title's line is 48 dp tall like the action; the 16 dp more than
  /// the other headers' line come out of the padding above and below, so
  /// the title sits where theirs does, also when the action wraps below it.
  /// The count is shown beside the action and heard with the heading.
  Widget _withAction(BuildContext context, Widget title, Widget action) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final insets = padding.resolve(Directionality.of(context));
    const taken = (kMinInteractiveDimension - _minHeight) / 2;
    final spokenCount = countLabel ?? count?.toString();
    return Padding(
      padding: insets.copyWith(
        top: math.max(insets.top - taken, 0),
        bottom: math.max(insets.bottom - taken, 0),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Semantics(
              header: true,
              headingLevel: 2,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: title),
                  if (spokenCount != null)
                    Semantics(label: spokenCount, child: const SizedBox()),
                ],
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count case final count?)
                ExcludeSemantics(
                  child: Text(
                    '$count',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              Flexible(child: action),
            ],
          ),
        ],
      ),
    );
  }
}

enum _HeaderSlot { title, trailing }

/// [title] with [trailing] at the end of its line where the trailing fits
/// on one line in [trailingMaxWidth] and the title's longest word in the
/// rest, else with [trailing] at the start of a line of its own below.
class _TitleAndTrailing
    extends SlottedMultiChildRenderObjectWidget<_HeaderSlot, RenderBox> {
  const new({
    required this.trailingMaxWidth,
    required this.title,
    required this.trailing,
  });

  final double trailingMaxWidth;
  final Widget title;
  final Widget? trailing;

  @override
  Iterable<_HeaderSlot> get slots => _HeaderSlot.values;

  @override
  Widget? childForSlot(_HeaderSlot slot) => switch (slot) {
    _HeaderSlot.title => title,
    _HeaderSlot.trailing => trailing,
  };

  @override
  _RenderTitleAndTrailing createRenderObject(BuildContext context) =>
      _RenderTitleAndTrailing(
        textDirection: Directionality.of(context),
        trailingMaxWidth: trailingMaxWidth,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTitleAndTrailing renderObject,
  ) {
    renderObject
      ..textDirection = Directionality.of(context)
      ..trailingMaxWidth = trailingMaxWidth;
  }
}

typedef _TitleLayout = ({Size size, Offset title, Offset trailing});

class _RenderTitleAndTrailing extends RenderBox
    with SlottedContainerRenderObjectMixin<_HeaderSlot, RenderBox> {
  new({required this._textDirection, required this._trailingMaxWidth});

  static const _gap = 8.0;

  TextDirection get textDirection => _textDirection;
  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  double get trailingMaxWidth => _trailingMaxWidth;
  double _trailingMaxWidth;
  set trailingMaxWidth(double value) {
    if (value == _trailingMaxWidth) return;
    _trailingMaxWidth = value;
    markNeedsLayout();
  }

  RenderBox get _title => childForSlot(_HeaderSlot.title)!;
  RenderBox? get _trailing => childForSlot(_HeaderSlot.trailing);

  // The mixin's order changes when a slot's child is replaced, as the title
  // is when it starts or stops shrinking; screen readers would then hear
  // the trailing first.
  @override
  Iterable<RenderBox> get children => [
    for (final slot in _HeaderSlot.values) ?childForSlot(slot),
  ];

  static double _longestWord(RenderBox child) =>
      child.getMinIntrinsicWidth(double.infinity).ceilToDouble();

  static double _oneLine(RenderBox child) =>
      child.getMaxIntrinsicWidth(double.infinity).ceilToDouble();

  /// The trailing's width beside the title, or null where it goes below.
  double? _besideWidth(RenderBox trailing, double width) {
    final oneLine = _oneLine(trailing);
    final fits =
        oneLine <= math.min(trailingMaxWidth, width) &&
        _longestWord(_title) <= width - oneLine - _gap;
    return fits ? oneLine : null;
  }

  _TitleLayout _layout(BoxConstraints constraints, ChildLayouter layoutChild) {
    final title = _title;
    final trailing = _trailing;
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : getMaxIntrinsicWidth(double.infinity);
    Offset at(double start, Size child, double top) => Offset(
      textDirection == TextDirection.ltr ? start : width - start - child.width,
      top,
    );
    if (trailing == null) {
      final titleSize = layoutChild(
        title,
        BoxConstraints.tightFor(width: width),
      );
      final size = constraints.constrain(Size(width, titleSize.height));
      return (
        size: size,
        title: at(0, titleSize, (size.height - titleSize.height) / 2),
        trailing: Offset.zero,
      );
    }
    if (_besideWidth(trailing, width) case final besideWidth?) {
      final besideSize = layoutChild(
        trailing,
        BoxConstraints(maxWidth: math.min(trailingMaxWidth, width)),
      );
      final titleSize = layoutChild(
        title,
        BoxConstraints.tightFor(width: width - besideWidth - _gap),
      );
      final size = constraints.constrain(
        Size(width, math.max(titleSize.height, besideSize.height)),
      );
      return (
        size: size,
        title: at(0, titleSize, (size.height - titleSize.height) / 2),
        trailing: at(
          width - besideSize.width,
          besideSize,
          (size.height - besideSize.height) / 2,
        ),
      );
    }
    final titleSize = layoutChild(title, BoxConstraints.tightFor(width: width));
    final belowSize = layoutChild(trailing, BoxConstraints(maxWidth: width));
    final height = titleSize.height + belowSize.height;
    final size = constraints.constrain(Size(width, height));
    final top = (size.height - height) / 2;
    return (
      size: size,
      title: at(0, titleSize, top),
      trailing: at(0, belowSize, top + titleSize.height),
    );
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _layout(constraints, ChildLayoutHelper.dryLayoutChild).size;

  @override
  void performLayout() {
    final layout = _layout(constraints, ChildLayoutHelper.layoutChild);
    size = layout.size;
    (_title.parentData! as BoxParentData).offset = layout.title;
    if (_trailing case final trailing?) {
      (trailing.parentData! as BoxParentData).offset = layout.trailing;
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _title.getMinIntrinsicWidth(height),
    _trailing?.getMinIntrinsicWidth(height) ?? 0,
  );

  @override
  double computeMaxIntrinsicWidth(double height) {
    final trailing = _trailing;
    return _title.getMaxIntrinsicWidth(height) +
        (trailing == null ? 0 : _gap + trailing.getMaxIntrinsicWidth(height));
  }

  double _intrinsicHeight(
    double width,
    double Function(RenderBox child, double width) heightOf,
  ) {
    final title = _title;
    final trailing = _trailing;
    if (trailing == null) return heightOf(title, width);
    if (_besideWidth(trailing, width) case final besideWidth?) {
      return math.max(
        heightOf(title, width - besideWidth - _gap),
        heightOf(trailing, besideWidth),
      );
    }
    return heightOf(title, width) + heightOf(trailing, width);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _intrinsicHeight(
    width,
    (child, width) => child.getMinIntrinsicHeight(width),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _intrinsicHeight(
    width,
    (child, width) => child.getMaxIntrinsicHeight(width),
  );

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children) {
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }
}
