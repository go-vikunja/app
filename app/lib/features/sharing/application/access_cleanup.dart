import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';

part 'access_cleanup.g.dart';

/// What the server deletes of whoever loses access to a project when a
/// share, a team member or a team is removed; the confirmations say it, as
/// the web's do.
enum AccessCleanup {
  /// Not said: the server is older than 2.7.0, or its version cannot be read.
  none,

  /// Their task assignments, subscriptions and webhooks.
  fixed,

  /// Their task assignments and subscriptions; the user chooses about their
  /// webhooks and the share links they created
  /// ([Capability.accessRemovalChoice]).
  chosen,
}

AccessCleanup accessCleanupOf(ServerConnection? connection) {
  if (connection == null) return AccessCleanup.none;
  if (connection.capabilities.has(Capability.accessRemovalChoice)) {
    return AccessCleanup.chosen;
  }
  return connection.info.version?.isAtLeast(2, 7) ?? false
      ? AccessCleanup.fixed
      : AccessCleanup.none;
}

/// [accessCleanupOf] for the active account's server.
@riverpod
AccessCleanup activeServerAccessCleanup(Ref ref) => ref.watch(
  accountsProvider.select(
    (accounts) => accessCleanupOf(accounts.value?.activeAccount?.connection),
  ),
);
