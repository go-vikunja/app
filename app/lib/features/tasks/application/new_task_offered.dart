import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/features/projects/application/projects_provider.dart';
import 'package:vikunja_mobile/features/tasks/application/default_project.dart';

part 'new_task_offered.g.dart';

/// Whether the app offers New task, on the Overview, Upcoming and saved
/// filters and as the launcher shortcut: only while a project of the
/// active account takes new tasks, the rule of the home-screen widgets'
/// Add. Null while the accounts or the projects load, false signed out.
@riverpod
bool? newTaskOffered(Ref ref) {
  final signedIn = ref.watch(
    accountsProvider.select(
      (accounts) => switch (accounts.value) {
        final accounts? => accounts.activeAccountId != null,
        null => null,
      },
    ),
  );
  if (signedIn != true) return signedIn;
  return switch (ref.watch(projectsProvider).value) {
    final projects? => defaultProjectFor(projects) != null,
    null => null,
  };
}
