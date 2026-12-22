import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/widgets/adaptive_dialog_action.dart';
import 'package:vikunja_mobile/features/sharing/application/access_cleanup.dart';
import 'package:vikunja_mobile/features/sharing/presentation/access_removal_dialog.dart';
import 'package:vikunja_mobile/features/tasks/presentation/confirm_dialog.dart';

Future<AccessLossCleanup?> confirmLeaveTeam(
  BuildContext context, {
  required String team,
  required AccessCleanup cleanup,
}) {
  final l10n = context.l10n;
  return confirmAccessRemoval(
    context,
    title: l10n.teamLeaveTitle(team),
    loss: l10n.teamLeaveBody,
    confirmLabel: l10n.teamLeaveConfirm,
    cleanup: cleanup,
    self: true,
  );
}

Future<AccessLossCleanup?> confirmRemoveMember(
  BuildContext context, {
  required String name,
  required AccessCleanup cleanup,
}) {
  final l10n = context.l10n;
  return confirmAccessRemoval(
    context,
    title: l10n.teamRemoveTitle(name),
    loss: l10n.teamRemoveBody(name),
    confirmLabel: l10n.teamRemoveConfirm,
    cleanup: cleanup,
  );
}

Future<AccessLossCleanup?> confirmDeleteTeam(
  BuildContext context, {
  required String team,
  required AccessCleanup cleanup,
}) {
  final l10n = context.l10n;
  return confirmAccessRemoval(
    context,
    title: l10n.teamDeleteTitle(team),
    loss: l10n.teamDeleteBody,
    confirmLabel: l10n.teamDeleteConfirm,
    cleanup: cleanup,
    includesSelf: true,
  );
}

/// Leaving as the only admin while others stay would leave a team nobody
/// can change; the server does not prevent it.
Future<void> explainOnlyAdmin(BuildContext context) {
  final l10n = context.l10n;
  return showAdaptiveDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (context) => AlertDialog.adaptive(
      scrollable: true,
      title: Text(l10n.teamOnlyAdminTitle),
      content: Text(l10n.teamOnlyAdminBody),
      actions: [
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          isDefault: true,
          child: Text(l10n.teamOk),
        ),
      ],
    ),
  );
}

/// The last member cannot leave; true when the user deletes the team
/// instead (which asks again).
Future<bool> offerDeleteInstead(BuildContext context) {
  final l10n = context.l10n;
  return confirmAdaptive(
    context,
    title: l10n.teamLastMemberTitle,
    body: l10n.teamLastMemberBody,
    confirmLabel: l10n.teamDeleteConfirm,
    destructive: true,
  );
}
