import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/network/network_profile_providers.dart';
import 'package:vikunja_mobile/core/network/origin_key.dart';
import 'package:vikunja_mobile/features/account_settings/application/web_settings_pages.dart';
import 'package:vikunja_mobile/features/common/presentation/external_link.dart';
import 'package:vikunja_mobile/features/connection/application/cleartext_consent.dart';
import 'package:vikunja_mobile/features/onboarding/presentation/connect/insecure_connection_dialog.dart';
import 'package:vikunja_mobile/features/session/application/session_check.dart';

final _log = Logger('WebSettingsPage');

/// Opens one of the web's settings pages for [entry] in the browser. As
/// before the sign-in, an http server without the permission for
/// unencrypted connections is asked first, since these pages ask for the
/// password (decision log: Connections).
Future<void> openWebSettingsPage(
  BuildContext context,
  WidgetRef ref,
  RegisteredAccount entry,
  WebSettingsPage page,
) async {
  if (!await _cleartextAccepted(context, ref, entry.connection) ||
      !context.mounted) {
    return;
  }
  // The access token outlives a session that a password change or turning
  // on two-factor authentication ended.
  if (page == WebSettingsPage.password || page == WebSettingsPage.totp) {
    ref.read(sessionCheckProvider).refreshOnNextCheck(entry.id);
  }
  await openExternalOrSay(
    context,
    ref,
    webSettingsPageUri(entry.connection, page),
  );
}

/// A permission that cannot be written opens nothing, as for the sign-in.
Future<bool> _cleartextAccepted(
  BuildContext context,
  WidgetRef ref,
  ServerConnection connection,
) async {
  final profiles = ref.read(networkProfilesProvider);
  if (!await needsCleartextConsent(profiles, connection)) return true;
  if (!context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  if (!await confirmInsecureConnection(context, rootUri: connection.rootUri)) {
    return false;
  }
  try {
    await profiles.consentToCleartext(OriginKey.of(connection.rootUri));
    return true;
  } on Object catch (error) {
    _log.warning('Storing the consent failed: ${error.runtimeType}');
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.connectionSaveFailed)));
    return false;
  }
}
