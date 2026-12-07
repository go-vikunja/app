import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/readable_app_bar.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/app/router/pop_pages_over_shell.dart';
import 'package:vikunja_mobile/core/activity/activity_item.dart';
import 'package:vikunja_mobile/core/repositories/activity_repository.dart';
import 'package:vikunja_mobile/core/repositories/activity_repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/trash_repository_providers.dart';
import 'package:vikunja_mobile/core/time/clock_tick_provider.dart';
import 'package:vikunja_mobile/features/common/presentation/announce.dart';
import 'package:vikunja_mobile/features/common/presentation/centered_scroll_view.dart';
import 'package:vikunja_mobile/features/common/presentation/empty_state.dart';
import 'package:vikunja_mobile/features/common/presentation/local_change.dart';
import 'package:vikunja_mobile/features/common/presentation/refreshable_list.dart';
import 'package:vikunja_mobile/features/common/presentation/screen_title.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/inbox/application/activity_sections.dart';
import 'package:vikunja_mobile/features/inbox/application/inbox_providers.dart';
import 'package:vikunja_mobile/features/inbox/presentation/inbox_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/task_opener.dart';

final _log = Logger('Inbox');

/// The server's notifications for the active account as this device holds
/// them, newest first by day; a tap marks one read and opens its task
/// (read online when it is not on this device), its project when that is
/// on this device, or the team the user was added to.
class InboxScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen>
    with RefreshableList<InboxScreen> {
  @override
  ProviderListenable<Object?> get repositoryProvider =>
      activityRepositoryProvider;

  /// Far enough back that what was read elsewhere is read here too.
  @override
  Future<void>? startRefresh() =>
      ref.read(activityRepositoryProvider)?.refresh(wholeWindow: true);

  Future<void> _markAllRead() async {
    final repository = ref.read(activityRepositoryProvider);
    if (repository == null) return;
    final said = context.l10n.inboxMarkedAllRead;
    final announcer = Announcer.of(context);
    final saved = await saveLocalChange(
      context,
      repository.markAllRead,
      action: 'Marking all activity read',
    );
    if (saved) announcer.say(said);
  }

  Future<void> _open(ActivityItem item) async {
    final repository = ref.read(activityRepositoryProvider);
    if (repository == null) return;
    if (!item.isRead) unawaited(_markRead(repository, item.id));
    switch (item.kind) {
      case ActivityKind.projectCreated:
        await _openProject(item.projectId);
      // The task may be in the bin, which the opener says, with Restore.
      case ActivityKind.taskDeleted
          when item.taskId != null && ref.read(activeServerHasTrashProvider):
        await ref
            .read(taskOpenerProvider)
            .openDeletedInActiveAccount(
              item.taskId!,
              gone: (l10n) => l10n.taskOpenNotFound,
            );
      case ActivityKind.taskDeleted:
        _showSnackBar(context.l10n.taskOpenNotFound);
      case ActivityKind.teamMemberAdded:
        if (item.teamId case final teamId?) {
          unawaited(GoRouter.of(context).push(AppRoutes.team(teamId)));
        }
      case ActivityKind.other:
        break;
      case _:
        await _openTask(item.taskId, commentId: item.commentId);
    }
  }

  Future<void> _markRead(ActivityRepository repository, int id) async {
    try {
      await repository.markRead(id);
    } on Object catch (error) {
      _log.warning('Could not mark a notification read: ${error.runtimeType}');
    }
  }

  /// A task that is not on this device is read online; a comment's opens
  /// at the comment.
  Future<void> _openTask(int? taskId, {int? commentId}) async {
    if (taskId == null) {
      _showSnackBar(context.l10n.taskOpenFailed);
      return;
    }
    await ref
        .read(taskOpenerProvider)
        .openInActiveAccount(TaskById(taskId), commentId: commentId);
  }

  /// The project's screen is in a tab: the pages over the shell go first,
  /// this one included, each as if the user went back.
  Future<void> _openProject(int? projectId) async {
    final project = projectId == null
        ? null
        : await ref.read(projectRepositoryProvider)?.find(projectId);
    if (!mounted) return;
    if (project == null) {
      _showSnackBar(context.l10n.inboxProjectNotLocal);
      return;
    }
    final router = GoRouter.of(context);
    if (await popPagesOverShell(router) != LeaveOutcome.left) return;
    router.go(AppRoutes.project(project.id));
  }

  void _showSnackBar(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final items = ref.watch(inboxItemsProvider);
    // Not the badge's count, which leaves the server's reminders out.
    final anyUnread = items.value?.any((item) => !item.isRead) ?? false;
    final now = ref.watch(clockTickProvider);

    return Scaffold(
      appBar: ReadableAppBar(
        maxWidth: ReadableWidth.list,
        title: ScreenTitle(l10n.activityTitle),
        actions: [
          RefreshButton(onPressed: refreshing ? null : refresh),
          IconButton(
            onPressed: anyUnread ? () => unawaited(_markAllRead()) : null,
            tooltip: l10n.inboxMarkAllRead,
            icon: const Icon(Icons.done_all),
          ),
        ],
      ),
      body: buildRefreshable(
        items,
        loadingLabel: l10n.activityLoading,
        maxWidth: ReadableWidth.list,
        builder: (value, notice) => _InboxList(
          sections: groupActivityByDay(value, now),
          now: now,
          notice: notice,
          onTap: (item) => unawaited(_open(item)),
        ),
      ),
    );
  }
}

class _InboxList extends StatelessWidget {
  const new({
    required this.sections,
    required this.now,
    required this.notice,
    required this.onTap,
  });

  final List<ActivitySection> sections;
  final DateTime now;
  final Widget? notice;
  final ValueChanged<ActivityItem> onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (sections.isEmpty) {
      return CenteredScrollView(
        header: notice,
        maxWidth: ReadableWidth.list,
        child: EmptyState(
          icon: Icons.notifications_none,
          title: l10n.activityEmptyTitle,
          body: l10n.inboxEmptyBody,
        ),
      );
    }
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverReadableWidth.group(
          maxWidth: ReadableWidth.list,
          slivers: [
            if (notice case final notice?) NoticeSliver(notice: notice),
            for (final section in sections)
              SliverSectionCard(
                title: _dayTitle(l10n, section.day),
                itemCount: section.items.length,
                itemBuilder: (context, index) {
                  final item = section.items[index];
                  return InboxRow(
                    key: ValueKey(item.id),
                    item: item,
                    now: now,
                    onTap: () => onTap(item),
                  );
                },
              ),
            const SliverSafeArea(
              top: false,
              sliver: SliverToBoxAdapter(child: SizedBox(height: 16)),
            ),
          ],
        ),
      ],
    );
  }

  String _dayTitle(AppLocalizations l10n, ActivityDay day) => switch (day) {
    ActivityDay.today => l10n.inboxToday,
    ActivityDay.yesterday => l10n.inboxYesterday,
    ActivityDay.earlier => l10n.inboxEarlier,
  };
}
