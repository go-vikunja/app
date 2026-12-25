import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/repositories/task_lists.dart';
import 'package:vikunja_mobile/core/repositories/task_repository.dart';

const markedDoneSnackBarDuration = Duration(seconds: 3);

/// The done toggle's write with its haptic; answers where the task was
/// before, for [writeTaskUndo].
Future<TaskPlaces> writeTaskDone(
  TaskRepository repository,
  Task task, {
  required bool done,
}) async {
  unawaited(HapticFeedback.selectionClick());
  return await repository.setDone(task.id, done: done) ?? unknownPlaces;
}

/// The Undo of a done: [task] and its [places] as they were before, so a
/// repeating task gets its dates back and a card its column.
Future<void> writeTaskUndo(
  TaskRepository repository,
  Task task,
  TaskPlaces places,
) {
  unawaited(HapticFeedback.selectionClick());
  return repository.undoDone(task, places: places);
}

Future<void> writeTaskFavorite(
  TaskRepository repository,
  Task task, {
  required bool favorite,
}) {
  unawaited(HapticFeedback.selectionClick());
  return repository.setFavorite(task.id, favorite: favorite);
}

/// "Marked as done · Undo" in [messenger], else in the one of [context],
/// replacing a snackbar still up. Completes with how it closed; [onUndo]
/// runs when Undo is tapped.
Future<SnackBarClosedReason> showMarkedDoneSnackBar(
  BuildContext context, {
  required VoidCallback onUndo,
  ScaffoldMessengerState? messenger,
}) => showMarkedDoneSnackBarIn(
  messenger ?? ScaffoldMessenger.of(context),
  l10n: context.l10n,
  persist: MediaQuery.accessibleNavigationOf(context),
  onUndo: onUndo,
);

/// [showMarkedDoneSnackBar] without a context, e.g. from a sheet that is
/// going: [persist] under a screen reader. Without [replace] it queues
/// behind a snackbar still up.
Future<SnackBarClosedReason> showMarkedDoneSnackBarIn(
  ScaffoldMessengerState messenger, {
  required AppLocalizations l10n,
  required bool persist,
  required VoidCallback onUndo,
  bool replace = true,
}) {
  if (replace) messenger.hideCurrentSnackBar();
  final controller = messenger.showSnackBar(
    SnackBar(
      content: Text(l10n.taskMarkedDone),
      duration: markedDoneSnackBarDuration,
      // With an action a snackbar persists by default; this one goes after
      // its duration, except under a screen reader, whose user needs the
      // time to reach Undo.
      persist: persist,
      action: SnackBarAction(label: l10n.undo, onPressed: onUndo),
    ),
  );
  return controller.closed;
}
