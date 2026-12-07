import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/menu_items.dart';

enum ColumnAction {
  rename,
  limit,
  done,
  defaultColumn,
  moveLeft,
  moveRight,
  delete,
}

/// A column's options in the web's order, in groups. Move left and right
/// show only where the column can go; Delete is disabled, saying why, with
/// [cannotDelete]. The done and default column change the view, which
/// needs admin rights, so they show only with [canChangeView]. While
/// [saving], a progress indicator stands in for the button.
class ColumnMenuButton extends StatelessWidget {
  const new({
    required this.bucket,
    required this.isDone,
    required this.isDefault,
    required this.canMoveLeft,
    required this.canMoveRight,
    required this.onSelected,
    this.cannotDelete,
    this.canChangeView = true,
    this.saving = false,
    this.enabled = true,
    super.key,
  });

  final Bucket bucket;
  final bool isDone;
  final bool isDefault;
  final bool canMoveLeft;
  final bool canMoveRight;
  final ValueChanged<ColumnAction> onSelected;

  /// Why the column cannot be deleted, e.g. as the board's last one.
  final String? cannotDelete;
  final bool canChangeView;
  final bool saving;

  /// False while another column change is on its way.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (saving) {
      return SizedBox.square(
        dimension: kMinInteractiveDimension,
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              semanticsLabel: l10n.boardColumnSaving,
            ),
          ),
        ),
      );
    }
    final error = Theme.of(context).colorScheme.error;
    final limit = bucket.limit;
    return PopupMenuButton<ColumnAction>(
      tooltip: l10n.boardColumnOptionsFor(bucket.title),
      enabled: enabled,
      icon: Icon(Icons.adaptive.more),
      onSelected: onSelected,
      itemBuilder: (context) => [
        menuItem(
          ColumnAction.rename,
          icon: Icons.edit_outlined,
          label: l10n.boardColumnRename,
        ),
        menuItem(
          ColumnAction.limit,
          icon: Icons.format_list_numbered,
          label: l10n.boardColumnLimit(
            limit > 0 ? '$limit' : l10n.boardColumnLimitNotSet,
          ),
        ),
        if (canChangeView) ...[
          const PopupMenuDivider(),
          CheckedMenuItem(
            value: ColumnAction.done,
            checked: isDone,
            label: l10n.boardDoneColumn,
            hint: l10n.boardDoneColumnHintExtended,
          ),
          CheckedMenuItem(
            value: ColumnAction.defaultColumn,
            checked: isDefault,
            label: l10n.boardDefaultColumn,
            hint: l10n.boardDefaultColumnHint,
          ),
        ],
        if (canMoveLeft || canMoveRight) const PopupMenuDivider(),
        if (canMoveLeft)
          menuItem(
            ColumnAction.moveLeft,
            icon: Icons.arrow_back,
            label: l10n.boardColumnMoveLeft,
          ),
        if (canMoveRight)
          menuItem(
            ColumnAction.moveRight,
            icon: Icons.arrow_forward,
            label: l10n.boardColumnMoveRight,
          ),
        const PopupMenuDivider(),
        menuItem(
          ColumnAction.delete,
          icon: Icons.delete_outline,
          label: l10n.boardColumnDelete,
          color: cannotDelete == null ? error : null,
          enabled: cannotDelete == null,
          hint: cannotDelete,
        ),
      ],
    );
  }
}
