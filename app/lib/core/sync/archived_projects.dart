import 'package:vikunja_domain/vikunja_domain.dart';

/// Archived projects and their descendants, ascending: `GET /tasks` leaves
/// their tasks out, so they are pulled through their project.
List<int> archivedProjectIds(Iterable<Project> projects) {
  final parentOf = {for (final p in projects) p.id: p.parentProjectId};
  final archived = {
    for (final p in projects)
      if (p.isArchived) p.id,
  };
  bool isArchived(int id) {
    final seen = <int>{};
    for (var current = id; seen.add(current); current = parentOf[current]!) {
      if (archived.contains(current)) return true;
      if (!parentOf.containsKey(current)) return false;
    }
    return false;
  }

  return [
    for (final p in projects)
      if (isArchived(p.id)) p.id,
  ]..sort();
}

/// The projects below [projectId] at any depth; a parent cycle ends.
List<Project> projectsBelow(Iterable<Project> projects, int projectId) {
  final children = <int, List<Project>>{};
  for (final project in projects) {
    children.putIfAbsent(project.parentProjectId, () => []).add(project);
  }
  final seen = {projectId};
  final below = <Project>[];
  for (var next = -1; next < below.length; next++) {
    final parent = next < 0 ? projectId : below[next].id;
    for (final child in children[parent] ?? const <Project>[]) {
      if (seen.add(child.id)) below.add(child);
    }
  }
  return below;
}

/// The projects whose tasks a view of [projectId] that includes subprojects
/// lists besides its own: those below it that are not archived themselves,
/// also below an archived one, as Vikunja 2.9 picks them. A guest's
/// database holds only the shared project, without a parent, as the server
/// never lists subprojects to a link share.
Set<int> listedSubprojectIds(Iterable<Project> projects, int projectId) => {
  for (final project in projectsBelow(projects, projectId))
    if (!project.isArchived) project.id,
};
