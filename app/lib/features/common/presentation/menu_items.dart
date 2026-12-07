import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/features/common/presentation/title_and_hint.dart';

/// An item of a popup menu: [icon] muted in the leading slot, or in
/// [color] with the label, and [hint] under the label, or [spokenHint] for
/// a screen reader alone. Without [icon] the slot stays empty, so every
/// label of a menu starts at one line, also beside a [CheckedMenuItem]; a
/// menu without any icon or check passes [iconSlot] false on every item.
PopupMenuItem<T> menuItem<T>(
  T value, {
  required String label,
  IconData? icon,
  Color? color,
  bool enabled = true,
  String? hint,
  String? spokenHint,
  bool iconSlot = true,
}) => PopupMenuItem(
  value: value,
  enabled: enabled,
  child: _ItemRow(
    icon: icon,
    color: color,
    label: label,
    hint: hint,
    spokenHint: spokenHint,
    iconSlot: iconSlot,
  ),
);

/// A popup menu item that turns something on or off, its check in the
/// leading slot where a [menuItem] has its icon.
class CheckedMenuItem<T> extends PopupMenuItem<T> {
  const new({
    required T super.value,
    required this.checked,
    required this.label,
    this.hint,
    super.enabled,
    super.key,
  }) : super(child: null);

  final bool checked;
  final String label;
  final String? hint;

  @override
  PopupMenuItemState<T, CheckedMenuItem<T>> createState() =>
      _CheckedMenuItemState<T>();
}

class _CheckedMenuItemState<T>
    extends PopupMenuItemState<T, CheckedMenuItem<T>> {
  @override
  Widget buildChild() => _ItemRow(
    icon: widget.checked ? Icons.done : null,
    label: widget.label,
    hint: widget.hint,
  );

  @override
  Widget buildSemantics({required Widget child}) => Semantics(
    role: SemanticsRole.menuItemCheckbox,
    enabled: widget.enabled,
    checked: widget.checked,
    button: true,
    child: child,
  );
}

class _ItemRow extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    this.color,
    this.hint,
    this.spokenHint,
    this.iconSlot = true,
  });

  final IconData? icon;
  final Color? color;
  final String label;
  final String? hint;
  final String? spokenHint;
  final bool iconSlot;

  @override
  Widget build(BuildContext context) {
    final hint = this.hint;
    final row = Row(
      children: [
        if (iconSlot || icon != null) ...[
          SizedBox.square(
            dimension: 24,
            child: icon == null
                ? null
                : Icon(
                    icon,
                    color:
                        color ?? Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
          ),
          const SizedBox(width: 12),
        ],
        Flexible(
          child: hint == null
              ? Text(label, style: TextStyle(color: color))
              : TitleAndHint(title: label, hint: hint),
        ),
      ],
    );
    return spokenHint == null ? row : Semantics(hint: spokenHint, child: row);
  }
}
