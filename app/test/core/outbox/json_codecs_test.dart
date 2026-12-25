import 'dart:convert';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/core/auth/session_manager.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/db/app_database.dart';
import 'package:vikunja_mobile/core/outbox/failure_json.dart';
import 'package:vikunja_mobile/core/outbox/new_task_json.dart';
import 'package:vikunja_mobile/core/outbox/posted_at_json.dart';
import 'package:vikunja_mobile/core/outbox/set_aside_upload_json.dart';
import 'package:vikunja_mobile/core/outbox/sync_problem.dart';
import 'package:vikunja_mobile/core/outbox/task_changes_json.dart';
import 'package:vikunja_mobile/core/outbox/upload_json.dart';

void main() {
  group('TaskChanges', () {
    test('round-trips every field, cleared dates included', () {
      final changes = TaskChanges(
        title: 'Renamed',
        description: '<p>html</p>',
        done: true,
        isFavorite: false,
        priority: 3,
        percentDone: 0.5,
        hexColor: 'ff0000',
        dueDate: DateChange.set(DateTime.utc(2026, 10, 12, 9)),
        startDate: const DateChange.clear(),
        repeatAfter: const Duration(days: 30),
        repeatMode: RepeatMode.fromCurrentDate,
        projectId: 9,
        projectBase: 7,
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'title': 'Renamed',
        'description': '<p>html</p>',
        'done': true,
        'is_favorite': false,
        'priority': 3,
        'percent_done': 0.5,
        'hex_color': 'ff0000',
        'due_date': '2026-10-12T09:00:00.000Z',
        'start_date': '',
        'repeat_after': 2592000,
        'repeat_mode': 2,
        'project_id': 9,
        'project_base': 7,
      });
      expect(decodeTaskChanges(json), changes);
    });

    test('a removed repeat is zero seconds in the default mode', () {
      const removed = TaskChanges(
        repeatAfter: Duration.zero,
        repeatMode: RepeatMode.afterAmount,
      );

      final json = encodeTaskChanges(removed);

      expect(jsonDecode(json), {'repeat_after': 0, 'repeat_mode': 0});
      expect(decodeTaskChanges(json), removed);
    });

    test('an empty change is an empty object', () {
      expect(encodeTaskChanges(const TaskChanges()), '{}');
      expect(decodeTaskChanges('{}').isEmpty, isTrue);
      expect(decodeTaskChanges('[]').isEmpty, isTrue);
    });

    test('a local date is stored in UTC', () {
      final local = DateTime(2026, 10, 12, 9);
      final decoded = decodeTaskChanges(
        encodeTaskChanges(TaskChanges(endDate: DateChange.set(local))),
      );
      expect(decoded.endDate, DateChange.set(local.toUtc()));
    });

    test('label and assignee changes are id deltas, reminders the whole '
        'list', () {
      final changes = TaskChanges(
        labels: const IdSetChange(added: {7, 3}, removed: {9}),
        assignees: const IdSetChange(removed: {2}),
        reminders: [
          TaskReminder(reminder: DateTime.utc(2026, 10, 12, 8)),
          const TaskReminder(
            relativePeriod: Duration(hours: -2),
            relativeTo: ReminderRelativeTo.dueDate,
          ),
          TaskReminder(
            reminder: DateTime.utc(2026, 10, 13, 9),
            relativePeriod: const Duration(days: 1),
            relativeTo: ReminderRelativeTo.startDate,
          ),
        ],
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'labels': {
          'added': [3, 7],
          'removed': [9],
        },
        'assignees': {
          'added': <int>[],
          'removed': [2],
        },
        'reminders': [
          {'reminder': '2026-10-12T08:00:00.000Z', 'relative_period': 0},
          {'relative_period': -7200, 'relative_to': 'due_date'},
          {
            'reminder': '2026-10-13T09:00:00.000Z',
            'relative_period': 86400,
            'relative_to': 'start_date',
          },
        ],
      });
      expect(decodeTaskChanges(json), changes);
    });

    test('an empty reminder list removes them all and stays a change', () {
      const cleared = TaskChanges(reminders: []);

      final json = encodeTaskChanges(cleared);

      expect(jsonDecode(json), {'reminders': <Object?>[]});
      final back = decodeTaskChanges(json);
      expect(back, cleared);
      expect(back.reminders, isEmpty);
      expect(back.isEmpty, isFalse);
    });

    test('a payload from before step 12b changes no label, assignee or '
        'reminder', () {
      final old = decodeTaskChanges('{"done":true,"priority":2}');

      expect(old, const TaskChanges(done: true, priority: 2));
      expect(old.labels, isNull);
      expect(old.assignees, isNull);
      expect(old.reminders, isNull);
    });

    test('relation changes are edges by kind and other task, sorted, '
        'temporary ids included', () {
      final changes = TaskChanges(
        title: 'Child',
        relations: RelationChange(
          added: {
            const TaskRelationRef(TaskRelationKind.related, 9),
            const TaskRelationRef(TaskRelationKind.parentTask, -3),
            const TaskRelationRef(TaskRelationKind.related, 4),
          },
          removed: {const TaskRelationRef(TaskRelationKind.blocked, 12)},
        ),
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'title': 'Child',
        'relations': {
          'added': [
            {'kind': 'parenttask', 'other': -3},
            {'kind': 'related', 'other': 4},
            {'kind': 'related', 'other': 9},
          ],
          'removed': [
            {'kind': 'blocked', 'other': 12},
          ],
        },
      });
      expect(decodeTaskChanges(json), changes);
      expect(json, encodeTaskChanges(decodeTaskChanges(json)));
    });

    test('a payload from before step 14 changes no relation; an edge of an '
        'unknown kind or without an id is skipped', () {
      expect(decodeTaskChanges('{"done":true}').relations, isNull);
      expect(
        decodeTaskChanges(
          '{"relations":{"added":[{"kind":"later","other":1},'
          '{"kind":"related"},{"kind":"related","other":2}]}}',
        ).relations,
        RelationChange(
          added: {const TaskRelationRef(TaskRelationKind.related, 2)},
        ),
      );
    });

    test('kanban placements are keyed by view, the position left out to '
        "keep the server's", () {
      const changes = TaskChanges(
        done: true,
        kanban: {
          81: BucketPlacement(bucketId: 13, position: 32768.5),
          80: BucketPlacement(bucketId: 3),
        },
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'done': true,
        'kanban': {
          '80': {'bucket_id': 3},
          '81': {'bucket_id': 13, 'position': 32768.5},
        },
      });
      expect(json.indexOf('"80"'), lessThan(json.indexOf('"81"')));
      expect(decodeTaskChanges(json), changes);
      expect(
        decodeTaskChanges('{"kanban":{"5":{"bucket_id":2,"position":7}}}')
            .kanban,
        {5: const BucketPlacement(bucketId: 2, position: 7)},
      );
    });

    test('a payload from before step 20 places nothing; a placement without '
        'a view or bucket id is skipped', () {
      expect(decodeTaskChanges('{"done":true}').kanban, isNull);
      expect(
        decodeTaskChanges(
          '{"kanban":{"x":{"bucket_id":1},"6":{"position":2},'
          '"7":{"bucket_id":4}}}',
        ).kanban,
        {7: const BucketPlacement(bucketId: 4)},
      );
    });

    test('list positions are keyed by view, beside the kanban placements', () {
      const changes = TaskChanges(
        kanban: {80: BucketPlacement(bucketId: 3)},
        positions: {71: 0.5, 70: 32768},
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'kanban': {
          '80': {'bucket_id': 3},
        },
        'positions': {'70': 32768.0, '71': 0.5},
      });
      expect(json.indexOf('"70"'), lessThan(json.indexOf('"71"')));
      expect(decodeTaskChanges(json), changes);
      expect(decodeTaskChanges('{"positions":{"5":7}}').positions, {5: 7.0});
    });

    test('a payload from before step 22 has no positions; one without a '
        'view or a number is skipped', () {
      expect(decodeTaskChanges('{"done":true}').positions, isNull);
      expect(
        decodeTaskChanges('{"positions":{"x":1,"6":"2","7":3.5}}').positions,
        {7: 3.5},
      );
    });

    test('the description base and checkbox taps are kept in order, by id '
        'or by position and text', () {
      const changes = TaskChanges(
        description: '<p>new</p>\r\n',
        descriptionBase: '<p>old \u{1F600}</p>',
        checklistToggles: [
          ChecklistToggle.byId('a1', checked: true),
          ChecklistToggle.byPosition(ordinal: 3, text: 'Eggs', checked: false),
        ],
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'description': '<p>new</p>\r\n',
        'description_base': '<p>old \u{1F600}</p>',
        'checklist_toggles': [
          {'item_id': 'a1', 'checked': true},
          {'ordinal': 3, 'text': 'Eggs', 'checked': false},
        ],
      });
      expect(decodeTaskChanges(json), changes);
    });

    test('a payload from before step 25 is an unchecked description; taps '
        'that cannot be read back make the change an edit', () {
      expect(
        decodeTaskChanges('{"description":"<p>x</p>"}'),
        const TaskChanges(description: '<p>x</p>'),
      );
      expect(
        decodeTaskChanges(
          '{"description":"x","description_base":"y","checklist_toggles":'
          '[{"item_id":"a","checked":true},{"ordinal":"1","checked":true}]}',
        ),
        const TaskChanges(description: 'x', descriptionBase: 'y'),
      );
    });
  });

  test('the views an Undo puts back round-trip, absent for none', () {
    const changes = TaskChanges(
      kanban: {80: BucketPlacement(bucketId: 2, position: 5)},
      positions: {82: 3},
      restoredViews: {82, 80},
    );

    final json = encodeTaskChanges(changes);

    expect((jsonDecode(json) as Map<String, Object?>)['restored_views'], [
      80,
      82,
    ]);
    expect(decodeTaskChanges(json), changes);
    expect(
      encodeTaskChanges(const TaskChanges(positions: {82: 3})),
      isNot(contains('restored_views')),
    );
  });

  group('done base', () {
    test('round-trips with dates and nulls, instants in UTC', () {
      final changes = TaskChanges(
        done: true,
        doneBase: DoneBase(
          dueDate: DateTime.utc(2026, 10, 12, 9),
          endDate: DateTime.parse('2026-10-12T11:30:00+02:00'),
        ),
      );

      final json = encodeTaskChanges(changes);

      expect(jsonDecode(json), {
        'done': true,
        'done_base': {
          'due': '2026-10-12T09:00:00.000Z',
          'start': null,
          'end': '2026-10-12T09:30:00.000Z',
          'done_at': null,
        },
      });
      final decoded = decodeTaskChanges(json);
      expect(decoded.doneBase!.dueDate, DateTime.utc(2026, 10, 12, 9));
      expect(decoded.doneBase!.endDate, DateTime.utc(2026, 10, 12, 9, 30));
      expect(decoded.doneBase!.endDate!.isUtc, isTrue);
      expect(decoded.doneBase!.startDate, isNull);
      expect(decoded.doneBase!.doneAt, isNull);

      final all = TaskChanges(
        done: true,
        doneBase: DoneBase(
          dueDate: DateTime.utc(2026, 10, 12, 9),
          startDate: DateTime.utc(2026, 10, 11, 9),
          endDate: DateTime.utc(2026, 10, 13, 9),
          doneAt: DateTime.utc(2026, 10, 11, 18, 5, 7),
        ),
      );
      expect(decodeTaskChanges(encodeTaskChanges(all)), all);
    });

    test('a payload without one, or with one that cannot be read, has '
        'none', () {
      expect(decodeTaskChanges('{"done":true}'), const TaskChanges(done: true));
      expect(decodeTaskChanges('{"done":true,"done_base":3}').doneBase, isNull);
      expect(
        decodeTaskChanges(
          '{"done":true,"done_base":{"due":5,"start":"x","done_at":true}}',
        ).doneBase,
        const DoneBase(),
      );
    });

    test('matches none of the probes on stored payloads', () {
      final json = encodeTaskChanges(
        TaskChanges(
          doneBase: DoneBase(
            dueDate: DateTime.utc(2026, 10, 12, 9),
            doneAt: DateTime.utc(2026, 10, 11),
          ),
        ),
      );

      for (final probe in [
        '"done"',
        '"kanban"',
        '"positions"',
        '"relations"',
        '"project_id"',
      ]) {
        expect(json, isNot(contains(probe)));
      }
    });
  });

  group('cover image', () {
    test('a cover change round-trips; 0 clears', () {
      for (final id in [0, 12]) {
        final changes = TaskChanges(coverImageAttachmentId: id);
        expect(decodeTaskChanges(encodeTaskChanges(changes)), changes);
        expect(jsonDecode(encodeTaskChanges(changes)), {
          'cover_image_attachment_id': id,
        });
      }
    });
  });

  group('QueuedUpload', () {
    test('round-trips under short keys, the type only when known', () {
      const upload = QueuedUpload(
        file: 'abc',
        fileName: 'Ünïcødé 日本.txt',
        size: 20971520,
        mimeType: 'text/plain',
      );
      final back = decodeQueuedUpload(encodeQueuedUpload(upload));
      expect(back.file, upload.file);
      expect(back.fileName, upload.fileName);
      expect(back.size, upload.size);
      expect(back.mimeType, upload.mimeType);
      expect(
        jsonDecode(
          encodeQueuedUpload(
            const QueuedUpload(file: 'a', fileName: 'b', size: 0),
          ),
        ),
        {'file': 'a', 'name': 'b', 'size': 0},
      );
    });

    test('an unreadable payload names no stored copy', () {
      expect(decodeQueuedUpload('{}').file, isEmpty);
      expect(decodeQueuedUpload('[]').fileName, isEmpty);
    });
  });

  group('SetAsideUpload', () {
    test('round-trips the op and its time, instants in UTC; an unreadable '
        'entry is skipped', () {
      final created = DateTime(2026, 10, 10, 9, 15);
      final last = DateTime.utc(2026, 10, 10, 12, 0, 5, 250);
      final failed = OutboxRow(
        id: 'a1',
        sequence: 0,
        kind: OutboxOperationKind.uploadAttachment.name,
        taskId: 4,
        payload: withPostedAt(
          encodeQueuedUpload(
            const QueuedUpload(file: 'abc', fileName: 'a.png', size: 3),
          ),
          last,
        ),
        createdAt: created,
        attempts: 2,
        nextAttemptAt: DateTime.utc(2026, 10, 10, 12, 1),
        lastAttemptAt: last,
        state: 'failed',
        lastError: encodeFailure(const Forbidden()),
        sentAt: DateTime.utc(2026, 10, 10, 11),
      );
      final waiting = OutboxRow(
        id: 'b2',
        sequence: 0,
        kind: OutboxOperationKind.uploadAttachment.name,
        taskId: 4,
        payload: encodeQueuedUpload(
          const QueuedUpload(file: 'def', fileName: 'b.txt', size: 1),
        ),
        createdAt: DateTime.utc(2026, 10, 10, 9, 16),
        attempts: 0,
        state: 'pending',
      );
      final until = DateTime(2026, 10, 10, 12, 0, 20);

      final json = encodeSetAsideUploads([
        SetAsideUpload(op: failed, until: until),
        SetAsideUpload(op: waiting, until: until),
      ]);

      final stored = jsonDecode(json) as List<Object?>;
      expect(stored.last, {
        'id': 'b2',
        'task': 4,
        'payload': waiting.payload,
        'created': DateTime.utc(2026, 10, 10, 9, 16).millisecondsSinceEpoch,
        'attempts': 0,
        'state': 'pending',
        'until': until.millisecondsSinceEpoch,
      });
      final back = decodeSetAsideUploads(json);
      expect(
        [for (final entry in back) entry.op],
        [failed.copyWith(createdAt: created.toUtc()), waiting],
      );
      expect(back.first.op.createdAt.isUtc, isTrue);
      expect(back.first.until, until.toUtc());
      expect(back.first.until.isUtc, isTrue);
      expect(postedAtOf(back.first.op.payload), last);

      final withBroken = jsonEncode([
        {'id': 'c3', 'task': 4},
        {...stored.last! as Map<String, Object?>, 'sent': 'yesterday'},
        stored.first,
      ]);
      expect(
        [for (final entry in decodeSetAsideUploads(withBroken)) entry.op.id],
        ['a1'],
      );
      expect(decodeSetAsideUploads(null), isEmpty);
      expect(decodeSetAsideUploads('not json'), isEmpty);
      expect(decodeSetAsideUploads('{"id":"a1"}'), isEmpty);
    });
  });

  group('NewTask', () {
    test('round-trips every field under the wire names', () {
      final task = NewTask(
        projectId: 7,
        title: 'Water the plants',
        description: '<p>Every pot</p>',
        dueDate: DateTime.utc(2026, 10, 12, 9),
        startDate: DateTime(2026, 10, 12, 8),
        priority: TaskPriority.high,
        percentDone: 0.3,
        hexColor: 'ff4136',
        repeatAfter: const Duration(days: 7),
        repeatMode: RepeatMode.monthly,
        isFavorite: true,
      );

      final json = encodeNewTask(task);

      expect(jsonDecode(json), {
        'project_id': 7,
        'title': 'Water the plants',
        'description': '<p>Every pot</p>',
        'due_date': '2026-10-12T09:00:00.000Z',
        'start_date': DateTime(2026, 10, 12, 8).toUtc().toIso8601String(),
        'priority': 3,
        'percent_done': 0.3,
        'hex_color': 'ff4136',
        'repeat_after': 604800,
        'repeat_mode': 1,
        'is_favorite': true,
      });
      final back = decodeNewTask(json);
      expect(back.startDate, DateTime(2026, 10, 12, 8).toUtc());
      expect(back.startDate!.isUtc, isTrue);
      expect(back.endDate, isNull);
      expect(decodeNewTask(encodeNewTask(back)), back);
    });

    test('reminders go with the create in the stored form', () {
      final task = NewTask(
        projectId: 7,
        title: 'Call back',
        dueDate: DateTime.utc(2026, 10, 12, 9),
        reminders: [
          const TaskReminder(
            relativePeriod: Duration(minutes: -30),
            relativeTo: ReminderRelativeTo.dueDate,
          ),
          TaskReminder(reminder: DateTime(2026, 10, 11, 18)),
        ],
      );

      final json = encodeNewTask(task);

      expect((jsonDecode(json) as Map<String, Object?>)['reminders'], [
        {'relative_period': -1800, 'relative_to': 'due_date'},
        {
          'reminder': DateTime(2026, 10, 11, 18).toUtc().toIso8601String(),
          'relative_period': 0,
        },
      ]);
      final back = decodeNewTask(json);
      expect(back.reminders.last.reminder, DateTime(2026, 10, 11, 18).toUtc());
      expect(back.reminders.first, task.reminders.first);
      expect(decodeNewTask(encodeNewTask(back)), back);
    });

    test('the defaults fill what an older payload leaves out', () {
      final task = decodeNewTask('{"project_id":1,"title":"Bare"}');

      expect(task, const NewTask(projectId: 1, title: 'Bare'));
    });

    test('anything but an object is unreadable', () {
      expect(() => decodeNewTask('[]'), throwsFormatException);
    });
  });

  group('posted at', () {
    test('a create or upload reads as before beside the time its request '
        'last left the device, in UTC; a payload without one has none; a '
        'later time replaces it', () {
      const task = NewTask(projectId: 7, title: 'Buy milk', isFavorite: true);
      const upload = QueuedUpload(
        file: 'abc',
        fileName: 'photo.png',
        size: 3,
        mimeType: 'image/png',
      );
      final first = DateTime.utc(2026, 10, 10, 12);
      final second = DateTime(2026, 10, 10, 15, 30);

      final create = withPostedAt(encodeNewTask(task), first);
      final queued = withPostedAt(encodeQueuedUpload(upload), second);

      expect(postedAtOf(encodeNewTask(task)), isNull);
      expect(postedAtOf(encodeQueuedUpload(upload)), isNull);
      expect(decodeNewTask(create), task);
      expect(postedAtOf(create), first);
      expect(postedAtOf(create)!.isUtc, isTrue);
      expect(postedAtOf(queued), second.toUtc());
      expect(postedAtOf(queued)!.isUtc, isTrue);
      final back = decodeQueuedUpload(queued);
      expect(back.file, upload.file);
      expect(back.fileName, upload.fileName);
      expect(back.size, upload.size);
      expect(back.mimeType, upload.mimeType);

      final again = withPostedAt(create, second);
      expect(postedAtOf(again), second.toUtc());
      expect(decodeNewTask(again), task);
    });
  });

  group('VikunjaFailure', () {
    final failures = <VikunjaFailure>[
      const NetworkFailure(NetworkProblem.tls, cause: 'dropped'),
      const TokenRejected(message: 'invalid token'),
      const SessionEnded(SessionEndReason.expired, code: 16003),
      const RefreshRaceLost(),
      const OAuthFailure(OAuthProblem.pkceMismatch, code: 17006),
      const Forbidden(code: 7003, message: 'no access'),
      const NotFound(code: 3001),
      const NotFound(code: 4040),
      const NotFound(),
      const RelatedTaskMissing(41, message: 'task does not exist'),
      const RelatedTaskMissing(42, code: 4040),
      const RelatedTaskMissing(43, code: 3018),
      const ValidationFailed(
        fieldErrors: {
          'title': ['must not be empty', 'too long'],
        },
        code: 4001,
      ),
      const RateLimited(retryAfter: Duration(seconds: 30)),
      const RateLimited(),
      const ServerFailure(502, code: 500, message: 'bad gateway'),
      const DomainError(412, code: 3008, message: 'archived'),
      const FileTooLarge(code: 4012),
      const FileTooLarge(code: 4035, message: 'too large'),
      const DescriptionConflict(),
      const UnexpectedResponse(418, message: 'teapot'),
      const UnexpectedResponse(null),
      const NotJsonResponse(200, message: 'text/html'),
    ];

    for (final failure in failures) {
      test('round-trips $failure', () {
        final back = decodeFailure(encodeFailure(failure));

        expect(back.runtimeType, failure.runtimeType);
        expect(back.code, failure.code);
        expect(back.message, failure.message);
        switch ((failure, back)) {
          case (final NetworkFailure a, final NetworkFailure b):
            expect(b.problem, a.problem);
            expect(b.cause, isNull);
          case (final SessionEnded a, final SessionEnded b):
            expect(b.reason, a.reason);
          case (final OAuthFailure a, final OAuthFailure b):
            expect(b.problem, a.problem);
          case (final RelatedTaskMissing a, final RelatedTaskMissing b):
            expect(b.otherTaskId, a.otherTaskId);
          case (final NotFound a, final NotFound b):
            expect(b.routeAbsent, a.routeAbsent);
          case (final ValidationFailed a, final ValidationFailed b):
            expect(b.fieldErrors, a.fieldErrors);
          case (final RateLimited a, final RateLimited b):
            expect(b.retryAfter, a.retryAfter);
          case (final ServerFailure a, final ServerFailure b):
            expect(b.statusCode, a.statusCode);
          case (final DomainError a, final DomainError b):
            expect(b.statusCode, a.statusCode);
          case (final UnexpectedResponse a, final UnexpectedResponse b):
            expect(b.statusCode, a.statusCode);
          case _:
            break;
        }
      });
    }

    test('a wait keeps the count in a row it left beside the failure, which '
        'reads back as it was', () {
      const gateway = ServerFailure(502);
      final kept = encodeFailure(gateway, countedInARow: 3);

      expect(countedInARowOf(kept), 3);
      expect(countedInARowOf(encodeFailure(gateway, countedInARow: 0)), 0);
      expect(countedInARowOf(encodeFailure(gateway)), isNull);
      expect('${decodeFailure(kept)}', '$gateway');
    });

    test('a request that got no token is stored as unreachable, with why it '
        'never left, and reads back as unreachable alone '
        '(decision log: Sessions)', () {
      for (final (cause, notSent) in const [
        (RefreshDeferred.race, 'deferred'),
        (RefreshDeferred.cutoff, 'deferred'),
        (RefreshDeferred.signIn, 'deferred'),
        (SecureStorageUnreadable(PlatformException), 'storage'),
      ]) {
        final stored = encodeFailure(
          NetworkFailure(NetworkProblem.timeout, cause: cause),
        );

        expect(jsonDecode(stored), {
          'kind': 'network',
          'problem': 'unreachable',
          'not_sent': notSent,
        });
        expect(
          decodeFailure(stored),
          isA<NetworkFailure>()
              .having((f) => f.problem, 'problem', NetworkProblem.unreachable)
              .having((f) => f.cause, 'cause', isNull),
        );
      }
    });

    test('a missing related task without a code reads as 4002', () {
      expect(
        decodeFailure('{"kind":"related_task_missing","other_task_id":5}'),
        isA<RelatedTaskMissing>()
            .having((f) => f.otherTaskId, 'otherTaskId', 5)
            .having((f) => f.code, 'code', 4002),
      );
    });

    test('an unknown kind reads as an unexpected response', () {
      expect(decodeFailure('{"kind":"future"}'), isA<UnexpectedResponse>());
      expect(decodeFailure('42'), isA<UnexpectedResponse>());
    });
  });
}
