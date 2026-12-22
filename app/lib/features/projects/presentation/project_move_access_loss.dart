import 'package:flutter/widgets.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/access_loss_dialog.dart';

/// Sends a project move or a parent change through [send]. When the server
/// asks first, because people who lose access through it own webhooks or
/// created share links in what moves (Vikunja 2.9 and later on v2), asks
/// the user and sends it again with their choice. False when they
/// cancelled: the server changed nothing. Any other failure passes through.
Future<bool> sendAskingAboutAccessLoss(
  BuildContext context, {
  required String project,
  required Future<void> Function(AccessLossCleanup? accessLoss) send,
}) async {
  try {
    await send(null);
    return true;
  } on AccessLossNeedsConfirmation catch (asked) {
    if (!context.mounted) return false;
    final choice = await confirmMoveAccessLoss(
      context,
      project: project,
      webhooks: asked.webhooks,
      linkShares: asked.linkShares,
    );
    if (choice == null) return false;
    await send(choice);
    return true;
  }
}

/// Says that people lose access through the move of [project] and what the
/// server deletes for them, as the web's question does, and offers to
/// delete their webhooks (checked) and the share links they created
/// (unchecked). An option shows when the server named some of them, or
/// without its count when it named none the app could read. Null when
/// cancelled.
Future<AccessLossCleanup?> confirmMoveAccessLoss(
  BuildContext context, {
  required String project,
  required int? webhooks,
  required int? linkShares,
}) {
  final l10n = context.l10n;
  return confirmAccessLoss(
    context,
    title: l10n.projectMoveAccessLossTitle(project),
    body: [
      l10n.projectMoveAccessLossBody,
      '',
      l10n.shareCleanupOthersIntro,
      '• ${l10n.shareCleanupOthersAssignments}',
      '• ${l10n.shareCleanupOthersSubscriptions}',
    ].join('\n'),
    confirmLabel: l10n.projectMoveAccessLossConfirm,
    webhooks: webhooks == 0
        ? null
        : (
            label: l10n.accessLossDeleteWebhooks,
            detail: [
              if (webhooks != null)
                l10n.projectMoveAccessLossWebhookCount(webhooks),
              l10n.accessLossKeptWebhooks,
              l10n.accessLossOwnWebhooks,
            ].join('\n'),
          ),
    linkShares: linkShares == 0
        ? null
        : (
            label: l10n.accessLossRevokeLinks,
            detail: [
              if (linkShares != null)
                l10n.projectMoveAccessLossLinkCount(linkShares),
              l10n.accessLossKeptLinks,
            ].join('\n'),
          ),
  );
}
