import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_providers.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/core/time/clock_tick_provider.dart';
import 'package:vikunja_mobile/features/session/application/sign_out_controller.dart';
import 'package:vikunja_mobile/features/sync/application/offline_state.dart';
import 'package:vikunja_mobile/features/tasks/presentation/relative_time.dart';

/// A sync run of the active account now, as the banner's tap starts it;
/// the status stream reports the outcome.
void syncActiveAccountNow(WidgetRef ref) {
  final accountId = ref.read(activeAccountIdProvider);
  if (accountId == null) return;
  unawaited(
    ref
        .read(syncEngineProvider(accountId))
        .refreshInNewRun()
        .then<void>((_) {}, onError: (Object _) {}),
  );
}

/// The shell's strip while the last sync could not reach the server: the
/// saved data is shown, and when it was synced last. A tap syncs now.
/// Nothing while online.
class OfflineBanner extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(offlineProvider);
    if (offline == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final now = ref.watch(clockTickProvider);
    final running = ref.watch(
      syncStatusProvider.select((status) => status.value is SyncRunning),
    );
    // Like the Account tab's Sync now: a run would race a sign-out's wipe.
    // An ended session shows the session strip instead.
    final canSync = !running && !ref.watch(signOutControllerProvider);
    final lastSynced = switch (offline.lastSyncedAt) {
      final at? when isJustNow(at, now: now) => l10n.accountLastSyncedJustNow,
      final at? => l10n.accountLastSynced(
        formatRelativeTime(l10n, at.isAfter(now) ? now : at, now: now),
      ),
      null => l10n.accountNeverSynced,
    };
    final onTap = canSync ? () => syncActiveAccountNow(ref) : null;

    // The time ticks every minute and is only read on focus, as the value.
    return ShellStrip(
      icon: Icons.cloud_off_outlined,
      text: TextSpan(
        children: [
          TextSpan(text: l10n.offlineNotice),
          const TextSpan(text: ' · '),
          TextSpan(
            text: lastSynced,
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
      ),
      label: l10n.offlineNotice,
      value: lastSynced,
      trailingIcon: Icons.sync,
      onTapHint: l10n.accountSyncNow,
      onTap: onTap,
    );
  }
}

/// A strip at the bottom of the shell, above the bar: an icon, [text] and
/// [trailingIcon], which is greyed out while there is no [onTap]. Screen
/// readers hear it as one button, announced when it appears.
class ShellStrip extends StatelessWidget {
  const new({
    required this.icon,
    required this.text,
    required this.label,
    required this.trailingIcon,
    required this.onTapHint,
    required this.onTap,
    this.value,
    super.key,
  });

  final IconData icon;
  final InlineSpan text;
  final String label;
  final String? value;
  final IconData trailingIcon;
  final String onTapHint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onTap != null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      liveRegion: true,
      label: label,
      value: value,
      onTapHint: onTapHint,
      onTap: onTap,
      excludeSemantics: true,
      // It stays while its state lasts: at full text scale it would take a
      // third of a small screen from the saved data it is about.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Material(
          color: colors.surfaceContainerHighest,
          child: InkWell(
            onTap: onTap,
            child: SafeArea(
              top: false,
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: colors.onSurfaceVariant),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text.rich(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Icon(
                      trailingIcon,
                      size: 20,
                      color: enabled
                          ? colors.primary
                          : colors.onSurface.withValues(alpha: 0.38),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Marks the screens under the shell, which shows the [OfflineBanner]; a
/// list outside it, on a page over the shell, shows the offline notice
/// itself.
class OfflineBannerArea extends InheritedWidget {
  const new({required super.child, super.key});

  static bool contains(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OfflineBannerArea>() != null;

  @override
  bool updateShouldNotify(OfflineBannerArea oldWidget) => false;
}
