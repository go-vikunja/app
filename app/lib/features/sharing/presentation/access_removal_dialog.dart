import 'package:flutter/widgets.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/access_loss_dialog.dart';
import 'package:vikunja_mobile/features/sharing/application/access_cleanup.dart';
import 'package:vikunja_mobile/features/sharing/presentation/share_texts.dart';

/// Asks before a share, a team member or a team is removed: [loss] says who
/// loses access to what. [self] is the user giving up their own access,
/// whose webhooks the server always deletes; [includesSelf] a removal that
/// costs others access and may cost the user theirs. Null when cancelled.
Future<AccessLossCleanup?> confirmAccessRemoval(
  BuildContext context, {
  required String title,
  required String loss,
  required String confirmLabel,
  required AccessCleanup cleanup,
  bool self = false,
  bool includesSelf = false,
}) {
  final l10n = context.l10n;
  final chosen = cleanup == AccessCleanup.chosen;
  return confirmAccessLoss(
    context,
    title: title,
    body: accessRemovalBody(l10n, loss: loss, self: self, cleanup: cleanup),
    confirmLabel: confirmLabel,
    webhooks: chosen && !self
        ? (
            label: l10n.accessLossDeleteWebhooks,
            detail: [
              l10n.accessLossKeptWebhooks,
              if (includesSelf) l10n.accessLossOwnWebhooks,
            ].join('\n'),
          )
        : null,
    linkShares: chosen
        ? (
            label: self
                ? l10n.accessLossRevokeOwnLinks
                : l10n.accessLossRevokeLinks,
            detail: l10n.accessLossKeptLinks,
          )
        : null,
  );
}
