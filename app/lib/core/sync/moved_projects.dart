import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/sync/archived_projects.dart';

/// Whether a move to another parent on a server of [version] removes the
/// task assignments of the people who lose access through it, which bumps
/// no task's `updated`: Vikunja 2.9 and later, also over v1, where it
/// cannot be asked first, and a version the app cannot read.
bool moveRemovesLostAccess(ServerVersion? version) =>
    version?.isAtLeast(2, 9) ?? true;

/// [roots] and every project below them in [projects].
Set<int> withDescendants(Iterable<int> roots, Iterable<Project> projects) => {
  for (final root in roots) ...[
    root,
    for (final project in projectsBelow(projects, root)) project.id,
  ],
};
