import 'package:logging/logging.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/network/network_profiles.dart';
import 'package:vikunja_mobile/core/network/origin_key.dart';

final _log = Logger('CleartextConsent');

/// True for an http [connection] whose origin lacks the user's permission
/// for unencrypted connections, never given or revoked since (decision
/// log: Connections). A permission that cannot be read counts as missing,
/// so the question comes again.
Future<bool> needsCleartextConsent(
  NetworkProfiles profiles,
  ServerConnection connection,
) async {
  if (!connection.isInsecure) return false;
  try {
    final profile = await profiles.metadataFor(
      OriginKey.of(connection.rootUri),
    );
    return !(profile?.hasCleartextConsent ?? false);
  } on Object catch (error) {
    _log.info('Reading the consent failed: ${error.runtimeType}');
    return true;
  }
}
