import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/menu_items.dart';

enum TaskDetailMenuAction {
  moveToColumn,
  copyLink,
  share,
  addReaction,
  duplicate,
  delete,
}

/// The detail's More menu: Move to column… with [moves], Copy link and
/// Share with [links], Add reaction with [reacts] (a task without
/// reactions, whose row would hold only that), disabled while [offline],
/// then with [changes] Duplicate, disabled while [duplicating], and
/// Delete. [buttonKey] is its button's, whose place the share sheet
/// starts from on an iPad.
class TaskDetailMenu extends StatelessWidget {
  const new({
    required this.moves,
    required this.links,
    required this.changes,
    required this.duplicating,
    required this.inPane,
    required this.taskTitle,
    required this.onSelected,
    this.reacts = false,
    this.offline = false,
    this.buttonKey,
    super.key,
  });

  final bool moves;
  final bool links;
  final bool reacts;
  final bool offline;
  final bool changes;
  final bool duplicating;
  final bool inPane;
  final String taskTitle;
  final ValueChanged<TaskDetailMenuAction> onSelected;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final menuItems = <PopupMenuEntry<TaskDetailMenuAction>>[
      if (moves)
        menuItem(
          TaskDetailMenuAction.moveToColumn,
          icon: Icons.view_kanban_outlined,
          label: l10n.taskMoveToColumn,
        ),
      if (links) ...[
        menuItem(
          TaskDetailMenuAction.copyLink,
          icon: Icons.link,
          label: l10n.taskCopyLink,
        ),
        menuItem(
          TaskDetailMenuAction.share,
          icon: Icons.share_outlined,
          label: l10n.taskShareLink,
        ),
      ],
      if (reacts)
        menuItem(
          TaskDetailMenuAction.addReaction,
          icon: Icons.add_reaction_outlined,
          label: l10n.reactionAdd,
          enabled: !offline,
          spokenHint: offline ? l10n.commentFailedNeedsConnection : null,
        ),
      if (changes) ...[
        if (moves || links || reacts) const PopupMenuDivider(),
        menuItem(
          TaskDetailMenuAction.duplicate,
          icon: Icons.content_copy_outlined,
          label: l10n.taskDuplicate,
          enabled: !duplicating,
        ),
        const PopupMenuDivider(),
        menuItem(
          TaskDetailMenuAction.delete,
          icon: Icons.delete_outline,
          label: l10n.taskDelete,
          color: colors.error,
        ),
      ],
    ];
    return PopupMenuButton<TaskDetailMenuAction>(
      key: buttonKey,
      // Beside the screen's own More in the pane.
      tooltip: inPane ? l10n.taskDetailPaneMore(taskTitle) : l10n.moreActions,
      onSelected: onSelected,
      itemBuilder: (context) => menuItems,
    );
  }
}
