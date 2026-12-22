import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/widgets/adaptive_dialog_action.dart';
import 'package:vikunja_mobile/features/common/presentation/dialog_checkbox_row.dart';

typedef AccessLossOption = ({String label, String detail});

/// Asks before a change that costs people access. [webhooks] offers to
/// delete theirs (checked) and [linkShares] to delete the share links they
/// created (unchecked), as the web does; without an option its default
/// stands. Null when cancelled.
Future<AccessLossCleanup?> confirmAccessLoss(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  AccessLossOption? webhooks,
  AccessLossOption? linkShares,
}) async {
  var deleteWebhooks = true;
  var revokeLinkShares = false;
  final confirmed = await showAdaptiveDialog<bool>(
    context: context,
    builder: (context) => AlertDialog.adaptive(
      scrollable: true,
      title: Text(title),
      content: StatefulBuilder(
        builder: (context, setState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(body),
            if (webhooks != null || linkShares != null)
              const SizedBox(height: 12),
            if (webhooks != null)
              DialogCheckboxRow(
                label: webhooks.label,
                detail: webhooks.detail,
                value: deleteWebhooks,
                onChanged: (value) => setState(() => deleteWebhooks = value),
              ),
            if (linkShares != null)
              DialogCheckboxRow(
                label: linkShares.label,
                detail: linkShares.detail,
                value: revokeLinkShares,
                onChanged: (value) => setState(() => revokeLinkShares = value),
              ),
          ],
        ),
      ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(false),
          isDefault: true,
          child: Text(context.l10n.cancel),
        ),
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(true),
          isDestructive: true,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  if (!(confirmed ?? false)) return null;
  return AccessLossCleanup(
    deleteWebhooks: deleteWebhooks,
    revokeLinkShares: revokeLinkShares,
  );
}
