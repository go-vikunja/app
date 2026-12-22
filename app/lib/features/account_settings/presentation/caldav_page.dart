import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/readable_app_bar.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/repositories/account_security_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/account_settings_repository_providers.dart';
import 'package:vikunja_mobile/features/account_settings/application/integration_addresses.dart';
import 'package:vikunja_mobile/features/account_settings/application/totp_status_reading.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/account_security_failure.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/one_time_secret_view.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/security_list_body.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/sign_in_provider_name.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/external_link.dart';
import 'package:vikunja_mobile/features/common/presentation/latest_read.dart';
import 'package:vikunja_mobile/features/common/presentation/list_section_header.dart';
import 'package:vikunja_mobile/features/common/presentation/online_only_fab.dart';
import 'package:vikunja_mobile/features/common/presentation/refreshable_list.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/sync/application/page_reachability.dart';
import 'package:vikunja_mobile/features/tasks/presentation/confirm_dialog.dart';
import 'package:vikunja_mobile/features/tasks/presentation/moment_formatter.dart';

final _log = Logger('Caldav');

/// What a CalDAV app needs: the address and the username to copy, which
/// password works for this account, and the account's CalDAV tokens, read
/// from the server each time, with a new one (online) shown once and
/// Delete.
class CaldavPage extends ConsumerStatefulWidget {
  const new({this.knownTotp, super.key});

  /// The two-factor status the Account settings page read already, so it
  /// is not asked for again.
  final TotpStatus? knownTotp;

  @override
  ConsumerState<CaldavPage> createState() => _CaldavPageState();
}

class _CaldavPageState extends ConsumerState<CaldavPage>
    with PageReachability, LatestReads {
  final _tokens = LatestRead<List<CaldavToken>>();
  TotpStatus? _totp;
  bool _creating = false;

  /// From New token until the server's answer: the server has made the
  /// token by then, and only this page can show its value, once. It ends
  /// before [_creating], which lasts until the value's page closes, so a
  /// tap from outside that closes that page can close this one right after.
  bool _awaitingToken = false;
  int? _busyTokenId;
  String? _copiedValue;
  Timer? _copiedReset;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final repository = ref.read(accountSecurityRepositoryProvider);
    if (repository == null) return;
    unawaited(_loadTotp());
    await readLatest(
      _tokens,
      repository.caldavTokens,
      log: _log,
      what: 'the CalDAV tokens',
      onValue: (_) => noteReached(),
      onFailure: noteFailure,
    );
  }

  /// Whether the account password works for CalDAV depends on it.
  Future<void> _loadTotp() async {
    final repository = ref.read(accountSecurityRepositoryProvider);
    final entry = ref.read(accountsProvider).value?.activeAccount;
    if (repository == null || entry == null) return;
    final UserProfile? profile;
    try {
      profile = (await ref.read(accountSettingsProvider.future)).profile;
    } on Object catch (error) {
      _log.info('Reading the stored profile failed: ${error.runtimeType}');
      return;
    }
    if (!mounted) return;
    // A sign-in provider's account must use a token anyway.
    if (profile != null && !profile.isLocalUser) return;
    if (!entry.connection.capabilities.has(Capability.totp)) {
      setState(() => _totp = TotpStatus.notSetUp);
      return;
    }
    if (widget.knownTotp case final known?) {
      setState(() => _totp = known);
      return;
    }
    if (!canReadTotpStatus(entry.connection)) return;
    try {
      final status = await repository.totpStatus();
      if (mounted) setState(() => _totp = status);
    } on NotFound catch (failure) {
      // The server has two-factor authentication off.
      if (failure.routeAbsent && mounted) {
        setState(() => _totp = TotpStatus.notSetUp);
      }
    } on Object catch (error) {
      _log.info('Reading the two-factor status failed: ${error.runtimeType}');
    }
  }

  /// With local login off, a server from 2.9 takes no account password for
  /// CalDAV and counts no try as a wrong one. An unknown version counts as
  /// new: a token works on every server.
  static bool _passwordOff(ServerConnection connection) =>
      !connection.capabilities.has(Capability.localAuth) &&
      (connection.info.version?.isAtLeast(2, 9) ?? true);

  /// Ten wrong passwords lock the account there, also those a CalDAV app
  /// sends, and a token the server no longer knows counts as one.
  static bool _lockout(ServerConnection? connection) =>
      connection != null &&
      connection.capabilities.has(Capability.accountLockout) &&
      !_passwordOff(connection);

  void _showSnackBar(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copy(String text) async {
    final l10n = context.l10n;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on Object catch (error) {
      _log.info('Copying failed: ${error.runtimeType}');
      if (mounted) _showSnackBar(l10n.copyToClipboardFailed);
      return;
    }
    if (!mounted) return;
    unawaited(HapticFeedback.selectionClick());
    announce(context, l10n.copiedToClipboard);
    // Only Android 13 and later show a copy themselves.
    _copiedReset?.cancel();
    setState(() => _copiedValue = text);
    _copiedReset = Timer(
      const Duration(seconds: 2),
      () => setState(() => _copiedValue = null),
    );
  }

  Future<void> _create(String username) async {
    final repository = ref.read(accountSecurityRepositoryProvider);
    if (repository == null || _creating) return;
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    setState(() {
      _creating = true;
      _awaitingToken = true;
    });
    try {
      final created = await repository.createCaldavToken();
      if (!mounted) return;
      setState(() {
        _awaitingToken = false;
        _tokens.value = [...?_tokens.value, created.token];
      });
      if (_tokens.loading) unawaited(_load());
      unawaited(HapticFeedback.selectionClick());
      await navigator.push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => OneTimeSecretPage(
            pageTitle: l10n.caldavNewToken,
            secret: created.secret,
            title: l10n.oneTimeSecretCaldavTitle,
            usage: l10n.oneTimeSecretCaldavUsage(username),
          ),
        ),
      );
    } on Object catch (error) {
      _log.warning('Creating a CalDAV token failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) _showSnackBar(accountSecurityFailureText(l10n, error));
    } finally {
      if (mounted) {
        setState(() {
          _creating = false;
          _awaitingToken = false;
        });
      }
    }
  }

  Future<void> _delete(CaldavToken token) async {
    final repository = ref.read(accountSecurityRepositoryProvider);
    if (repository == null || _busyTokenId != null) return;
    final l10n = context.l10n;
    final lockout =
        _lockout(ref.read(accountsProvider).value?.activeAccount?.connection) &&
        (ref.read(accountSettingsProvider).value?.profile?.isLocalUser ?? true);
    final confirmed = await confirmAdaptive(
      context,
      title: l10n.caldavDeleteTitle(token.id),
      body: lockout ? l10n.caldavDeleteBodyLockout : l10n.caldavDeleteBody,
      confirmLabel: l10n.caldavDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyTokenId = token.id);
    try {
      await repository.deleteCaldavToken(token.id);
      if (!mounted) return;
      setState(() {
        if (_tokens.value case final tokens?) {
          _tokens.value = [
            for (final each in tokens)
              if (each.id != token.id) each,
          ];
        }
      });
      unawaited(HapticFeedback.selectionClick());
      announce(context, l10n.caldavTokenDeleted);
      if (_tokens.loading) unawaited(_load());
    } on Object catch (error) {
      _log.warning('Deleting a CalDAV token failed: ${error.runtimeType}');
      unawaited(HapticFeedback.heavyImpact());
      if (mounted) _showSnackBar(accountSecurityFailureText(l10n, error));
    } finally {
      if (mounted) setState(() => _busyTokenId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entry = ref.watch(
      accountsProvider.select((accounts) => accounts.value?.activeAccount),
    );
    final profile = ref.watch(accountSettingsProvider).value?.profile;
    final formatter = MomentFormatter.watch(context, ref);
    final offline = watchOffline();
    if (entry == null) return const Scaffold();
    final username = entry.account.username;
    final address = caldavPrincipalUri(entry.connection, username).toString();
    final tokens = _tokens.value;
    final password = switch ((profile, _totp)) {
      (final profile?, _) when !profile.isLocalUser => l10n.caldavTokenProvider(
        signInProviderName(profile.authProvider),
      ),
      _ when _passwordOff(entry.connection) => l10n.caldavTokenPasswordOff,
      (_?, TotpStatus.enabled) => l10n.caldavTokenTotp,
      _ when _lockout(entry.connection) => l10n.caldavTokenRecommended,
      (_?, TotpStatus.notSetUp || TotpStatus.setupStarted) =>
        l10n.caldavPasswordOrToken,
      _ => l10n.caldavTokenUnknown,
    };
    final mutedStyle = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );

    Widget copyRow(IconData icon, String label, String value, String tooltip) =>
        ListTile(
          leading: Icon(icon),
          title: Text(label),
          subtitle: SelectableText(value, style: theme.textTheme.bodyLarge),
          trailing: IconButton(
            onPressed: () => unawaited(_copy(value)),
            tooltip: tooltip,
            icon: Icon(_copiedValue == value ? Icons.check : Icons.copy),
          ),
        );

    return PopScope(
      canPop: !_awaitingToken,
      child: Scaffold(
        appBar: ReadableAppBar(
          maxWidth: ReadableWidth.form,
          title: ScreenTitle(l10n.caldavTitle),
          actions: [
            RefreshButton(
              onPressed: _tokens.loading ? null : () => unawaited(_load()),
            ),
          ],
        ),
        floatingActionButton: OnlineOnlyFab(
          icon: Icons.add,
          label: l10n.caldavNewToken,
          offline: offline,
          offlineReason: l10n.accountSecurityNeedsConnection,
          busy: _creating,
          busyLabel: l10n.accountSecurityWorking,
          onPressed: () => unawaited(_create(username)),
        ),
        body: SecurityListBody(
          loading: _tokens.loading && tokens == null,
          loadingLabel: l10n.caldavTokensLoading,
          failure: _tokens.failure,
          hasData: tokens != null,
          onRefresh: _load,
          belowFloatingButton: true,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Text(l10n.caldavIntro, style: mutedStyle),
              ),
              SectionCard(
                children: [
                  copyRow(
                    Icons.link,
                    l10n.caldavAddress,
                    address,
                    l10n.caldavCopyAddress,
                  ),
                  copyRow(
                    Icons.person_outline,
                    l10n.caldavUsername,
                    username,
                    l10n.caldavCopyUsername,
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(password, style: theme.textTheme.bodyMedium),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(l10n.caldavApiTokenHint, style: mutedStyle),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => unawaited(
                        GoRouter.of(context).push(AppRoutes.accountApiTokens),
                      ),
                      icon: const Icon(Icons.key_outlined),
                      label: Text(l10n.accountSettingsApiTokens),
                    ),
                    TextButton.icon(
                      onPressed: () => unawaited(
                        openExternalOrSay(context, ref, caldavDocsUri),
                      ),
                      icon: const Icon(Icons.open_in_new),
                      label: Text(l10n.caldavDocs),
                    ),
                  ],
                ),
              ),
              ListSectionHeader(
                title: l10n.caldavTokens,
                padding: SectionCard.headerPadding,
              ),
            ],
          ),
          empty: tokens != null && tokens.isEmpty
              ? EmptyState(
                  icon: Icons.key_off_outlined,
                  title: l10n.caldavTokensEmptyTitle,
                  body: l10n.caldavTokensEmptyBody,
                  compact: true,
                )
              : null,
          children: [
            if (tokens != null && tokens.isNotEmpty)
              SectionCard(
                children: [
                  for (final token in tokens)
                    ListTile(
                      key: ValueKey(token.id),
                      enabled: _busyTokenId == null,
                      leading: Icon(
                        Icons.key_outlined,
                        color: colors.onSurfaceVariant,
                      ),
                      title: Text(l10n.caldavTokenName(token.id)),
                      subtitle: switch (token.created) {
                        final created? => Text(
                          l10n.accountSecurityCreated(
                            formatter.absolute(created),
                          ),
                        ),
                        null => null,
                      },
                      trailing: _busyTokenId == token.id
                          ? SizedBox.square(
                              dimension: kMinInteractiveDimension,
                              child: Center(
                                child: SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    semanticsLabel: l10n.accountSecurityWorking,
                                  ),
                                ),
                              ),
                            )
                          // The button's colour rather than the icon's, so
                          // that it greys out while another token is deleted.
                          : IconButton(
                              onPressed: _busyTokenId == null
                                  ? () => unawaited(_delete(token))
                                  : null,
                              tooltip: l10n.caldavDeleteToken(token.id),
                              color: colors.error,
                              icon: const Icon(Icons.delete_outline),
                            ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
