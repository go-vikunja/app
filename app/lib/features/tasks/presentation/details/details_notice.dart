import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/failed_without_token.dart';
import 'package:vikunja_mobile/features/connection/presentation/connection_settings_action.dart';
import 'package:vikunja_mobile/features/tasks/presentation/relative_time.dart';

/// When what the device stored was read, for "Shown as of …": a read just
/// stored may be later than the clock's last tick.
String storedWhen(
  AppLocalizations l10n,
  DateTime at, {
  required DateTime now,
}) => formatRelativeTime(l10n, at.isAfter(now) ? now : at, now: now);

/// One quiet line about what the sheet could not read, with Retry, and the
/// way to the connection settings when they stopped the read ([failure]);
/// the rest of the sheet stays as it is. A read the session refused has no
/// Retry while the active account waits for a new sign-in, and has it
/// again afterwards.
class DetailsNotice extends ConsumerWidget {
  const new({
    required this.text,
    required this.onRetry,
    this.failure,
    super.key,
  });

  final String Function(AppLocalizations l10n) text;
  final VoidCallback onRetry;
  final Object? failure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needsReauth = ref.watch(
      accountsProvider.select(
        (accounts) =>
            accounts.value?.activeAccount?.account.needsReauth ?? false,
      ),
    );
    final canRetry = !(needsReauth && failedAsSessionEnd(failure));
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            children: [
              Icon(
                failedAsOutage(failure)
                    ? Icons.cloud_off_outlined
                    : Icons.error_outline,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text(l10n),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (canRetry)
                TextButton(onPressed: onRetry, child: Text(l10n.retry)),
            ],
          ),
          if (failedOnConnectionSettings(failure))
            ConnectionSettingsAction(error: failure, onChanged: onRetry),
        ],
      ),
    );
  }
}
