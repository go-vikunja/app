import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';

const _board = ProjectView(
  id: 7,
  projectId: 2,
  title: 'Board',
  kind: ProjectViewKind.kanban,
  position: 400,
  filter: ViewFilter(filter: 'done = false', sortBy: ['id']),
  bucketConfigurationMode: BucketConfigurationMode.manual,
  defaultBucketId: 3,
  doneBucketId: 5,
);

void main() {
  test('view filters are equal by value', () {
    expect(
      const ViewFilter(filter: 'a', sortBy: ['id'], orderBy: ['asc']),
      ViewFilter(filter: 'a', sortBy: List.of(['id']), orderBy: const ['asc']),
    );
    expect(
      const ViewFilter(filter: 'a').hashCode,
      const ViewFilter(filter: 'a').hashCode,
    );
    expect(
      const ViewFilter(sortBy: ['id']),
      isNot(const ViewFilter(sortBy: ['id', 'done'])),
    );
    expect(const ViewFilter(), isNot(const ViewFilter(includeNulls: true)));
    expect(const ViewFilter(), isNot(const ViewFilter(search: 's')));
    expect(
      const ViewFilter(),
      isNot(const ViewFilter(includeSubprojects: true)),
    );
    expect(
      const ViewFilter(includeSubprojects: true).hashCode,
      isNot(const ViewFilter().hashCode),
    );
  });

  group('ViewDraft', () {
    test('is equal by value', () {
      const draft = ViewDraft(title: 'List', kind: ProjectViewKind.list);

      expect(draft, const ViewDraft(title: 'List', kind: ProjectViewKind.list));
      expect(
        draft.hashCode,
        const ViewDraft(title: 'List', kind: ProjectViewKind.list).hashCode,
      );
      expect(
        draft,
        isNot(
          const ViewDraft(
            title: 'List',
            kind: ProjectViewKind.list,
            filter: ViewFilter(),
          ),
        ),
      );
    });

    test('as an update of the view it was read from, leaves unchanged '
        'what equals that view', () {
      const draft = ViewDraft(
        title: ' Columns ',
        kind: ProjectViewKind.kanban,
        filter: ViewFilter(filter: 'done = false', sortBy: ['id']),
        bucketConfigurationMode: BucketConfigurationMode.filter,
      );

      expect(draft.changedFrom(_board).unchanged, {
        ViewDraftField.kind,
        ViewDraftField.filter,
      });
      expect(
        const ViewDraft(
          title: ' Board',
          kind: ProjectViewKind.list,
          bucketConfigurationMode: BucketConfigurationMode.manual,
        ).changedFrom(_board).unchanged,
        {ViewDraftField.title, ViewDraftField.bucketConfigurationMode},
      );
      expect(draft.changedFrom(_board), isNot(draft));
      expect(
        draft.changedFrom(_board),
        const ViewDraft(
          title: ' Columns ',
          kind: ProjectViewKind.kanban,
          filter: ViewFilter(filter: 'done = false', sortBy: ['id']),
          bucketConfigurationMode: BucketConfigurationMode.filter,
          unchanged: {ViewDraftField.filter, ViewDraftField.kind},
        ),
      );
    });

    test("as an update, a filter that carries the view's "
        'include-subprojects with the same text leaves the filter '
        'unchanged', () {
      const view = ProjectView(
        id: 8,
        projectId: 2,
        title: 'List',
        kind: ProjectViewKind.list,
        filter: ViewFilter(filter: 'done = false', includeSubprojects: true),
      );

      expect(
        const ViewDraft(
          title: 'List',
          kind: ProjectViewKind.list,
          filter: ViewFilter(filter: 'done = false', includeSubprojects: true),
        ).changedFrom(view).unchanged,
        contains(ViewDraftField.filter),
      );
      expect(
        const ViewDraft(
          title: 'List',
          kind: ProjectViewKind.list,
          filter: ViewFilter(includeSubprojects: true),
        ).changedFrom(view).unchanged,
        isNot(contains(ViewDraftField.filter)),
      );
    });

    test('prints neither the title nor the filter', () {
      final text = ViewDraft(
        title: _board.title,
        kind: _board.kind,
        filter: _board.filter,
        bucketConfigurationMode: _board.bucketConfigurationMode,
        position: 150,
      ).toString();

      expect(text, contains('kanban'));
      expect(text, contains('mode: manual'));
      expect(text, contains('position: 150'));
      expect(
        ViewDraft(
          title: _board.title,
          kind: _board.kind,
          unchanged: const {ViewDraftField.title},
        ).toString(),
        contains('unchanged: title'),
      );
      expect(text, isNot(contains('Board')));
      expect(text, isNot(contains('done = false')));
    });
  });
}
