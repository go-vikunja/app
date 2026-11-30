import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/core/platform/app_shortcuts.dart';
import 'package:vikunja_mobile/features/tasks/application/new_task_offered.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/task_opener.dart';

final _log = Logger('NewTaskShortcut');

/// Offers the "New task" shortcut in the device language while
/// [newTaskOfferedProvider] says so, and takes it off the launcher signed
/// out or when no project takes new tasks; while that is not known yet the
/// launcher keeps what it shows. Opens the New task sheet over the Overview
/// when the app is opened with it, through the [TaskOpener] like a
/// home-screen widget's "+": while the app starts or runs its first sync the
/// shortcut waits; signed out it is dropped.
class NewTaskShortcutListener extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<NewTaskShortcutListener> createState() =>
      _NewTaskShortcutListenerState();
}

class _NewTaskShortcutListenerState
    extends ConsumerState<NewTaskShortcutListener> {
  late final TaskOpener _opener;
  late String _title;

  /// What this run put on the launcher: the shortcut's title, or null once
  /// removed. Before the first change [_launcherKnown] is false, as the
  /// launcher may still show the last run's.
  String? _launcherTitle;
  var _launcherKnown = false;

  @override
  void initState() {
    super.initState();
    _opener = ref.read(taskOpenerProvider);
    _quietly(
      'initialize',
      () => ref.read(appShortcutsProvider).initialize(_onAction),
    );
    ref.listenManual(newTaskOfferedProvider, (_, offered) => _show(offered));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _title = context.l10n.newTask;
    _show(ref.read(newTaskOfferedProvider));
  }

  void _show(bool? offered) {
    if (offered == null) return;
    final title = offered ? _title : null;
    if (_launcherKnown && title == _launcherTitle) return;
    _launcherKnown = true;
    _launcherTitle = title;
    final shortcuts = ref.read(appShortcutsProvider);
    if (title == null) {
      _quietly('remove', shortcuts.clearShortcuts);
    } else {
      _quietly('register', () => shortcuts.setNewTaskShortcut(title));
    }
  }

  void _quietly(String what, Future<void> Function() action) => unawaited(
    Future.sync(action).catchError((Object error) {
      // Shortcuts are a convenience; without them the app works as before.
      _log.fine('Could not $what the shortcuts: ${error.runtimeType}');
    }),
  );

  void _onAction(String type) {
    if (type != newTaskShortcutType || !mounted) return;
    _opener.requestNewTask();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
