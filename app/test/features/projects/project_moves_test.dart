import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/features/projects/application/project_moves.dart';
import 'package:vikunja_mobile/features/projects/application/project_tree.dart';

import '../../helpers/sample_data.dart';

void main() {
  final projects = [
    sampleProject(id: 1, title: 'Work', position: 200),
    sampleProject(id: 2, title: 'Home', position: 100),
    sampleProject(id: 3, title: 'Reports', parent: 1, position: 20),
    sampleProject(id: 4, title: 'Admin', parent: 1, position: 10),
    sampleProject(id: 5, title: 'Q1', parent: 3, position: 5),
    sampleProject(id: 6, title: 'Old', position: 300, archived: true),
    sampleProject(id: 7, title: 'Under old', parent: 6, position: 1000),
    sampleProject(id: 8, title: 'Shared', parent: 99, position: 150),
  ];

  ProjectTreeMoves movesOf(
    List<Project> projects, {
    bool includeArchived = true,
  }) => ProjectTreeMoves(
    buildProjectTree(projects, includeArchived: includeArchived),
    all: projects,
  );

  final moves = movesOf(projects);

  test('reads the tree as shown', () {
    expect(moves.childrenOf(0).map((project) => project.id), [2, 8, 1, 6]);
    expect(moves.childrenOf(1).map((project) => project.id), [4, 3]);
    expect(moves.shownParentOf(5), 3);
    expect(moves.shownParentOf(8), 0);
    expect(moves.isWithin(5, 1), isTrue);
    expect(moves.isWithin(1, 5), isFalse);
    expect(moves.isArchived(7), isTrue);
    expect(moves.isArchived(3), isFalse);
  });

  group('among its siblings', () {
    test('between its new neighbours, keeping the parent', () {
      expect(
        moves.plan(3, parentId: 1, index: 0),
        const MoveProject(projectId: 3, position: 5, parentProjectId: 1),
      );
      expect(
        moves.plan(2, parentId: 0, index: 2),
        const MoveProject(projectId: 2, position: 250, parentProjectId: 0),
      );
    });

    test('where it is already, it stays', () {
      expect(moves.plan(4, parentId: 1, index: 0), const ProjectStays());
      expect(moves.plan(3, parentId: 1, index: 5), const ProjectStays());
    });

    test('an orphan put on the top level keeps the parent it cannot see', () {
      expect(
        moves.plan(8, parentId: 0, index: 0),
        const MoveProject(projectId: 8, position: 50, parentProjectId: 99),
      );
    });
  });

  group('under another project', () {
    test('as the last subproject', () {
      expect(
        moves.plan(2, parentId: 1, index: 2),
        const MoveProject(
          projectId: 2,
          position: 20 + 65536,
          parentProjectId: 1,
        ),
      );
    });

    test('into a project without subprojects at 2^16', () {
      expect(
        moves.plan(2, parentId: 4, index: 0),
        const MoveProject(projectId: 2, position: 65536, parentProjectId: 4),
      );
    });

    test('out to the top level, right after its parent', () {
      expect(
        moves.plan(3, parentId: 0, index: 3),
        const MoveProject(projectId: 3, position: 250, parentProjectId: 0),
      );
    });
  });

  group('refused', () {
    test('into itself or below itself', () {
      expect(moves.plan(1, parentId: 1, index: 0), const ProjectMoveRefused());
      expect(moves.plan(1, parentId: 3, index: 0), const ProjectMoveRefused());
      expect(moves.plan(1, parentId: 5, index: 0), const ProjectMoveRefused());
    });

    test('an archived project, or one below it, moved or taking one', () {
      const parentArchived = ProjectMoveRefused(
        reason: ProjectMoveRefusal.parentArchived,
      );

      expect(moves.plan(6, parentId: 0, index: 0), const ProjectMoveRefused());
      expect(moves.plan(7, parentId: 0, index: 0), const ProjectMoveRefused());
      expect(moves.plan(2, parentId: 6, index: 1), parentArchived);
      expect(moves.plan(2, parentId: 7, index: 0), parentArchived);
    });

    test('a project not shown, or under one not shown', () {
      final hidden = movesOf(projects, includeArchived: false);

      expect(hidden.plan(2, parentId: 6, index: 0), const ProjectMoveRefused());
      expect(
        hidden.plan(42, parentId: 0, index: 0),
        const ProjectMoveRefused(),
      );
    });

    test('a place whose position would fall below 0.1: at the top of a '
        'level as a refusal of its own, as moving the first project down '
        'makes room', () {
      final low = movesOf([
        sampleProject(id: 1, title: 'First', position: 0.15),
        sampleProject(id: 2, title: 'Second', position: 5),
        sampleProject(id: 3, title: 'Child', parent: 1, position: 0.15),
        sampleProject(id: 4, title: 'Other child', parent: 1, position: 3),
      ]);

      expect(
        low.plan(2, parentId: 0, index: 0),
        const ProjectMoveRefused(reason: ProjectMoveRefusal.noRoomAtTop),
      );
      expect(
        low.plan(4, parentId: 1, index: 0),
        const ProjectMoveRefused(reason: ProjectMoveRefusal.noRoomAtTop),
      );
      expect(
        low.plan(2, parentId: 1, index: 0),
        const ProjectMoveRefused(reason: ProjectMoveRefusal.noRoomAtTop),
      );

      // Only where the first project can be moved down to make room.
      for (final first in [
        sampleProject(id: 1, title: 'First', position: 0.15, archived: true),
        sampleProject(
          id: 1,
          title: 'First',
          position: 0.15,
        ).copyWith(maxPermission: Permission.read),
      ]) {
        expect(
          movesOf([first, sampleProject(id: 2, title: 'Second', position: 5)])
              .plan(2, parentId: 0, index: 0),
          const ProjectMoveRefused(),
          reason: '$first',
        );
      }
      expect(
        low.plan(1, parentId: 0, index: 1),
        const MoveProject(
          projectId: 1,
          position: 5 + 65536,
          parentProjectId: 0,
        ),
      );
    });

    test('a project the user may only read, anywhere', () {
      final readOnly = movesOf([
        for (final project in projects)
          if (project.id == 2)
            project.copyWith(maxPermission: Permission.read)
          else
            project,
      ]);

      expect(
        readOnly.plan(2, parentId: 0, index: 2),
        const ProjectMoveRefused(),
      );
      expect(
        readOnly.plan(2, parentId: 1, index: 0),
        const ProjectMoveRefused(),
      );
    });

    test('another parent for a project the user may only write, as only '
        'admins may change it; its place among its siblings it may', () {
      final writable = movesOf([
        for (final project in projects)
          switch (project.id) {
            2 || 3 || 8 => project.copyWith(maxPermission: Permission.write),
            _ => project,
          },
      ]);

      expect(
        writable.plan(2, parentId: 1, index: 0),
        const ProjectMoveRefused(reason: ProjectMoveRefusal.adminOnly),
      );
      expect(
        writable.plan(3, parentId: 0, index: 3),
        const ProjectMoveRefused(reason: ProjectMoveRefusal.adminOnly),
      );
      expect(
        writable.plan(2, parentId: 0, index: 2),
        const MoveProject(projectId: 2, position: 250, parentProjectId: 0),
      );
      expect(
        writable.plan(3, parentId: 1, index: 0),
        const MoveProject(projectId: 3, position: 5, parentProjectId: 1),
      );
      expect(
        writable.plan(8, parentId: 0, index: 0),
        const MoveProject(projectId: 8, position: 50, parentProjectId: 99),
      );
    });

    test('under a parent the user may only read', () {
      final readOnlyParent = movesOf([
        for (final project in projects)
          if (project.id == 1)
            project.copyWith(maxPermission: Permission.read)
          else
            project.copyWith(maxPermission: Permission.admin),
      ]);

      expect(
        readOnlyParent.plan(2, parentId: 1, index: 0),
        const ProjectMoveRefused(
          reason: ProjectMoveRefusal.parentReadOnly,
          parentId: 1,
        ),
      );
      expect(
        readOnlyParent.plan(4, parentId: 0, index: 0),
        const MoveProject(projectId: 4, position: 50, parentProjectId: 0),
      );
    });

    test('under a new parent the user may only write, as every server from '
        '2.3.0 wants admin there too; its own subprojects still move among '
        'themselves and out', () {
      final writableParent = movesOf([
        for (final project in projects)
          if (project.id == 1)
            project.copyWith(maxPermission: Permission.write)
          else
            project.copyWith(maxPermission: Permission.admin),
      ]);

      expect(
        writableParent.plan(2, parentId: 1, index: 0),
        const ProjectMoveRefused(
          reason: ProjectMoveRefusal.parentAdminOnly,
          parentId: 1,
        ),
      );
      expect(
        writableParent.plan(5, parentId: 1, index: 0),
        const ProjectMoveRefused(
          reason: ProjectMoveRefusal.parentAdminOnly,
          parentId: 1,
        ),
      );
      expect(
        writableParent.plan(3, parentId: 1, index: 0),
        const MoveProject(projectId: 3, position: 5, parentProjectId: 1),
      );
      expect(
        writableParent.plan(4, parentId: 0, index: 0),
        const MoveProject(projectId: 4, position: 50, parentProjectId: 0),
      );
      expect(
        writableParent.plan(2, parentId: 4, index: 0),
        const MoveProject(projectId: 2, position: 65536, parentProjectId: 4),
      );
    });

    test('between neighbours sharing a position unless the title sorts '
        'between theirs', () {
      final tied = movesOf([
        sampleProject(id: 1, title: 'Alpha', position: 100),
        sampleProject(id: 2, title: 'Gamma', position: 100),
        sampleProject(id: 3, title: 'Beta', position: 300),
        sampleProject(id: 4, title: 'Zulu', position: 400),
      ]);

      expect(
        tied.plan(3, parentId: 0, index: 1),
        const MoveProject(projectId: 3, position: 100, parentProjectId: 0),
      );
      expect(tied.plan(4, parentId: 0, index: 1), const ProjectMoveRefused());
    });
  });

  test('a move shown before the server took it keeps what else the project '
      'has, its permission included', () {
    final project = sampleProject(id: 2, title: 'Home', position: 100).copyWith(
      maxPermission: Permission.write,
      owner: const User(id: 1, username: 'alice'),
    );
    const move = MoveProject(projectId: 2, position: 250, parentProjectId: 1);

    expect(
      move.applyTo(project),
      project.copyWith(position: 250, parentProjectId: 1),
    );
    expect(move.applyTo(project).maxPermission, Permission.write);
    expect(move.applyTo(projects.first), same(projects.first));
  });
}
