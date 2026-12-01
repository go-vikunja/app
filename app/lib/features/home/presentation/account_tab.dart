import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/readable_app_bar.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/repositories/account_settings_repository_providers.dart';
import 'package:vikunja_mobile/core/widgets/widget_providers.dart';
import 'package:vikunja_mobile/features/account_settings/application/web_settings_pages.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_deletion.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/web_settings_page_opener.dart';
import 'package:vikunja_mobile/features/accounts/presentation/account_actions.dart';
import 'package:vikunja_mobile/features/accounts/presentation/accounts_section.dart';
import 'package:vikunja_mobile/features/common/presentation/motion.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/common/presentation/settings_section.dart';
import 'package:vikunja_mobile/features/connection/presentation/browser_leg_hint.dart';
import 'package:vikunja_mobile/features/connection/presentation/connection_settings_action.dart';
import 'package:vikunja_mobile/features/connection/presentation/connection_tile.dart';
import 'package:vikunja_mobile/features/home/application/app_version.dart';
import 'package:vikunja_mobile/features/home/presentation/account_header.dart';
import 'package:vikunja_mobile/features/home/presentation/appearance_section.dart';
import 'package:vikunja_mobile/features/home/presentation/guest_note.dart';
import 'package:vikunja_mobile/features/home/presentation/guest_reauth_banner.dart';
import 'package:vikunja_mobile/features/home/presentation/organise_section.dart';
import 'package:vikunja_mobile/features/home/presentation/pending_changes_line.dart';
import 'package:vikunja_mobile/features/home/presentation/reauth_banner.dart';
import 'package:vikunja_mobile/features/home/presentation/reauth_banner_requests.dart';
import 'package:vikunja_mobile/features/home/presentation/server_notices.dart';
import 'package:vikunja_mobile/features/home/presentation/sync_problems_section.dart';
import 'package:vikunja_mobile/features/home/presentation/sync_status_section.dart';
import 'package:vikunja_mobile/features/notifications/presentation/notifications_section.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/connect/connection_error_card.dart';
import 'package:vikunja_mobile/features/privacy/presentation/privacy_section.dart';
import 'package:vikunja_mobile/features/session/application/sign_in_controller.dart';
import 'package:vikunja_mobile/features/session/application/sign_out_controller.dart';
import 'package:vikunja_mobile/features/session/presentation/background_sync_warning.dart';
import 'package:vikunja_mobile/features/session/presentation/sign_in_failure_message.dart';
import 'package:vikunja_mobile/features/sync/presentation/sync_progress_bar.dart';
import 'package:vikunja_mobile/features/widgets/presentation/widgets_section.dart';

/// Who is signed in with the way to the account's settings on the server,
/// a session that needs a new sign-in, the account's labels and teams, the
/// other accounts, the sync state with a note when the device limits the
/// background sync and the changes still waiting for it, what is set on
/// this device only (the home-screen widgets where the device can show
/// them, notifications, privacy), the appearance, the server with its
/// connection settings, sign-out and the line to the About page with the
/// app's version. A link-share guest gets a note on what it may do instead
/// of the settings and the labels and teams. A tap on the shell's session
/// strip while the tab is in front scrolls back to the banner.
class AccountTab extends ConsumerWidget {
  const new({super.key});

  Future<void> _signOut(
    BuildContext context,
    WidgetRef ref,
    RegisteredAccount entry,
  ) => removeAccount(context, ref, entry);

  void _openSettings(BuildContext context) =>
      unawaited(GoRouter.of(context).push(AppRoutes.accountSettings));

  /// The banner is the list's first row.
  void _showBanner(BuildContext context) {
    if (!context.mounted) return;
    final scroll = PrimaryScrollController.maybeOf(context);
    if (scroll == null || !scroll.hasClients) return;
    if (reduceMotionOf(context)) {
      scroll.jumpTo(0);
    } else {
      scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(reauthBannerRequestsProvider, (_, _) => _showBanner(context));
    final accounts = ref.watch(accountsProvider).value;
    final entry = accounts?.activeAccount;
    // Briefly null while the shell animates out after signing out.
    if (accounts == null || entry == null) return const Scaffold();

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final signIn = ref.watch(signInControllerProvider);
    final isSigningIn = signIn is SignInInProgress;
    final signingOut = ref.watch(signOutControllerProvider);
    final busy = signingOut || isSigningIn;
    final guest = entry.account.isLinkShare;
    // A guest has no profile on the server, so nothing to delete either.
    final (deletionScheduledAt, isLocalUser) = guest
        ? (null, false)
        : ref.watch(
            accountSettingsProvider.select(
              (state) => (
                state.value?.profile?.deletionScheduledAt,
                state.value?.profile?.isLocalUser ?? false,
              ),
            ),
          );
    final connection = entry.connection;
    final serverVersion =
        connection.info.version?.display ?? connection.info.rawVersion;
    final signOutLabel = switch ((signingOut, accounts.accounts.length > 1)) {
      (true, _) => l10n.homeSigningOut,
      _ when guest => l10n.guestRemove,
      (false, true) => l10n.homeSignOutOfThisAccount,
      (false, false) => l10n.homeSignOut,
    };
    const bannerPadding = EdgeInsets.fromLTRB(16, 8, 16, 8);

    return Scaffold(
      appBar: ReadableAppBar(
        maxWidth: ReadableWidth.form,
        title: ScreenTitle(l10n.tabAccount),
        bottom: const SyncProgressBar(),
      ),
      body: SafeArea(
        top: false,
        child: ReadableWidth.builder(
          maxWidth: ReadableWidth.form,
          builder: (_, _, inset) => ListView(
            // On every platform, for the session strip's scroll to the
            // banner.
            primary: true,
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
            children: [
              // During sign-out the logout's refresh can end the session,
              // which must not offer a sign-in racing the wipe.
              if (entry.account.needsReauth && !signingOut)
                Padding(
                  padding: bannerPadding,
                  // A guest's banner tells no reason.
                  child: guest
                      ? GuestReauthBanner(entry: entry)
                      : AccountReauthBanner(
                          entry: entry,
                          isSigningIn: isSigningIn,
                          onSignInAgain: () => unawaited(
                            signInAgainAfterHint(context, ref, entry),
                          ),
                        ),
                ),
              if (signIn case SignInFailed(:final error, :final serverRoot))
                Padding(
                  padding: bannerPadding,
                  child: ConnectionErrorCard(
                    message: describeSignInFailure(
                      l10n,
                      error,
                      serverRoot: serverRoot,
                      platform: theme.platform,
                    ),
                    action: ConnectionSettingsAction.appliesTo(error)
                        ? ConnectionSettingsAction(
                            error: error,
                            serverRoot: serverRoot,
                            foreground: theme.colorScheme.onErrorContainer,
                          )
                        : null,
                  ),
                ),
              // The account being signed out must not be changed or read
              // again on the server.
              AccountHeader(
                entry: entry,
                registered: accounts.accounts,
                onOpenSettings: busy || guest
                    ? null
                    : () => _openSettings(context),
              ),
              if (entry.account.projectId case final projectId? when guest)
                GuestNote(projectId: projectId),
              if (deletionScheduledAt != null)
                DeletionScheduledNote(
                  scheduledAt: deletionScheduledAt,
                  entry: entry,
                  isLocalUser: isLocalUser,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  // Cancelling needs the password, so the web's page does it.
                  onCancel: () => unawaited(
                    openWebSettingsPage(
                      context,
                      ref,
                      entry,
                      WebSettingsPage.deletion,
                    ),
                  ),
                ),
              if (!guest)
                SectionCard(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.manage_accounts_outlined),
                      title: Text(l10n.accountSettingsEntry),
                      subtitle: Text(l10n.accountSettingsEntrySubtitle),
                      trailing: const Icon(Icons.chevron_right),
                      enabled: !busy,
                      onTap: () => _openSettings(context),
                    ),
                  ],
                ),
              if (!guest) OrganiseSection(busy: busy),
              AccountsSection(busy: busy),
              SettingsSection(
                title: l10n.accountSyncHeading,
                children: [
                  SyncStatusSection(entry: entry, signingOut: signingOut),
                  const BackgroundSyncWarning(),
                  PendingChangesLine(
                    entry: entry,
                    canSend: !signingOut && !entry.account.needsReauth,
                  ),
                  SyncProblemsSection(entry: entry),
                ],
              ),
              if (ref.watch(widgetsSupportedProvider)) const WidgetsSection(),
              NotificationsSection(entry: entry),
              const PrivacySection(),
              const AppearanceSection(),
              SettingsSection(
                title: l10n.accountServerHeading,
                children: [
                  if (serverVersion.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.dns_outlined),
                      title: Text(l10n.overviewVikunjaVersion(serverVersion)),
                    ),
                  ConnectionTile(
                    serverRoot: connection.rootUri,
                    enabled: !signingOut,
                  ),
                  ServerNotices(info: connection.info),
                ],
              ),
              const SizedBox(height: 16),
              Center(
                child: OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => unawaited(_signOut(context, ref, entry)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  icon: signingOut
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.logout),
                  label: Text(signOutLabel),
                ),
              ),
              const _AboutLine(),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to the About page, with help, bug reports and the privacy
/// policy, named above the app's version (decision log: Look and layout).
class _AboutLine extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final (:version, :build) = ref.watch(appVersionProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Center(
        child: TextButton.icon(
          onPressed: () =>
              unawaited(GoRouter.of(context).push(AppRoutes.about)),
          icon: const Icon(Icons.info_outline, size: 18),
          label: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.accountAboutLine, textAlign: TextAlign.center),
              Text(
                build.isEmpty
                    ? l10n.accountAppVersionWithoutBuild(version)
                    : l10n.accountAppVersion(version, build),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
