import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_logic/vikunja_logic.dart' show safeFileName;
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/widgets/status_card.dart';
import 'package:vikunja_mobile/core/attachments/upload_policy.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/core/files/file_actions_providers.dart';
import 'package:vikunja_mobile/core/outbox/apply_task_changes.dart';
import 'package:vikunja_mobile/core/outbox/sync_problem.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/repositories/task_repository.dart';
import 'package:vikunja_mobile/core/text/project_titles.dart';
import 'package:vikunja_mobile/core/time/clock_tick_provider.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_message.dart';
import 'package:vikunja_mobile/features/common/presentation/local_change.dart';
import 'package:vikunja_mobile/features/home/presentation/description_conflict_sheet.dart';
import 'package:vikunja_mobile/features/home/presentation/sync_problem_message.dart';
import 'package:vikunja_mobile/features/projects/application/projects_provider.dart';
import 'package:vikunja_mobile/features/sync/application/outbox_providers.dart';
import 'package:vikunja_mobile/features/tasks/presentation/confirm_dialog.dart';
import 'package:vikunja_mobile/features/tasks/presentation/relative_time.dart';

/// The changes the server refused for good, each with Retry and Discard;
/// a description also changed on the web with a comparison of both
/// versions, which offers to keep either. Retry all beside the heading
/// while two or more offer Retry. Nothing while there are none.
class SyncProblemsSection extends ConsumerWidget {
  const new({required this.entry, super.key});

  final RegisteredAccount entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final problems =
        ref.watch(syncProblemsProvider).unwrapPrevious().value ?? const [];
    if (problems.isEmpty) return const SizedBox.shrink();

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final now = ref.watch(clockTickProvider);
    final retryable = [
      for (final problem in problems)
        if (_retryable(problem)) problem.operationId,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The button goes below the heading when large text leaves no
          // room.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Semantics(
                header: true,
                headingLevel: 2,
                child: Text(
                  l10n.accountSyncProblems,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
              if (retryable.length > 1)
                _RetryAllButton(operationIds: retryable),
            ],
          ),
          for (final problem in problems)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _ProblemCard(
                key: ValueKey(problem.operationId),
                problem: problem,
                now: now,
                accountId: entry.id,
                serverRoot: entry.connection.rootUri,
              ),
            ),
        ],
      ),
    );
  }
}

class _RetryAllButton extends ConsumerStatefulWidget {
  const new({required this.operationIds});

  final List<String> operationIds;

  @override
  ConsumerState<_RetryAllButton> createState() => _RetryAllButtonState();
}

class _RetryAllButtonState extends ConsumerState<_RetryAllButton> {
  bool _busy = false;

  /// The outbox reports the outcome through the problems and the count.
  Future<void> _retryAll() async {
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    setState(() => _busy = true);
    try {
      await saveLocalChange(
        context,
        () => repository.retrySyncProblems(widget.operationIds),
        action: 'Retrying every sync problem',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: !_busy && ref.watch(taskRepositoryProvider) != null
        ? () => unawaited(_retryAll())
        : null,
    icon: const Icon(Icons.refresh),
    label: Text(context.l10n.syncProblemsRetryAll),
  );
}

class _ProblemCard extends ConsumerStatefulWidget {
  const new({
    required this.problem,
    required this.now,
    required this.accountId,
    required this.serverRoot,
    super.key,
  });

  final SyncProblem problem;
  final DateTime now;
  final String accountId;
  final Uri serverRoot;

  @override
  ConsumerState<_ProblemCard> createState() => _ProblemCardState();
}

class _ProblemCardState extends ConsumerState<_ProblemCard> {
  bool _busy = false;

  /// Discard, and Use the web's, read the task from the server first; when
  /// that fails the card stays and a snackbar says why.
  Future<void> _discard() => _readingFromServer(
    (repository) => repository.discardSyncProblem(widget.problem.operationId),
  );

  /// Discarding a task create deletes the task with everything typed into
  /// it, so it asks first, as deleting the task does.
  Future<void> _confirmDiscard() async {
    final problem = widget.problem;
    if (problem.kind == OutboxOperationKind.createTask) {
      final l10n = context.l10n;
      final confirmed = await confirmAdaptive(
        context,
        title: l10n.syncProblemDiscardTaskTitle,
        body: isUnconfirmedWrite(problem.failure)
            ? l10n.syncProblemDiscardTaskBodyUnconfirmed(problem.taskTitle)
            : l10n.syncProblemDiscardTaskBody(problem.taskTitle),
        confirmLabel: l10n.syncProblemDiscard,
        destructive: true,
      );
      if (!confirmed || !mounted) return;
    }
    await _discard();
  }

  Future<void> _useWebDescription() => _readingFromServer(
    (repository) => repository.useWebDescription(widget.problem.operationId),
  );

  Future<void> _readingFromServer(
    Future<void> Function(TaskRepository repository) action,
  ) async {
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await saveLocalChange(
        context,
        () async {
          try {
            await action(repository);
          } on VikunjaFailure catch (failure) {
            if (mounted) _showReadFailure(failure);
          }
        },
        action: 'Resolving a sync problem',
        messenger: messenger,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showReadFailure(Object error) {
    final message = describeDataFailure(
      context.l10n,
      error,
      serverRoot: widget.serverRoot,
      platform: Theme.of(context).platform,
      stale: true,
      guest: ref.read(activeAccountIsGuestProvider),
    );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message.explanation)));
  }

  /// Reads the server's description and shows it next to the queued one;
  /// Keep mine then overwrites exactly that one.
  Future<void> _compareDescriptions() async {
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    final operationId = widget.problem.operationId;
    setState(() => _busy = true);
    final String? web;
    try {
      web = await repository.webDescription(operationId);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showReadFailure(error);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final choice = await showDescriptionConflictSheet(
      context,
      mine: widget.problem.changes?.description ?? '',
      web: web,
    );
    if (!mounted) return;
    switch ((choice, web)) {
      case (DescriptionChoice.mine, final String overwritten):
        await _resending(
          (repository) => repository.keepMyDescription(
            operationId,
            webDescription: overwritten,
          ),
        );
      case (DescriptionChoice.web, _):
        await _useWebDescription();
      case _:
        break;
    }
  }

  /// Overwrites the server's values of what a repeating task's notice held.
  Future<void> _keepHeld() => _resending(
    (repository) => repository.keepHeldChanges(widget.problem.operationId),
  );

  /// The outbox reports the outcome through the problems and the count.
  Future<void> _retry() => _resending(
    (repository) => repository.retrySyncProblem(widget.problem.operationId),
  );

  Future<void> _saveUpload(BuildContext buttonContext) async {
    if (_busy) return;
    final accountId = widget.accountId;
    if (ref.read(activeAccountIdProvider) != accountId) return;
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final box = buttonContext.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final files = ref.read(fileActionsProvider);
    final downloads = ref.read(attachmentDownloadsProvider);
    setState(() => _busy = true);
    try {
      await saveLocalChange(
        context,
        () async {
          final copy = await repository.failedUploadCopy(
            widget.problem.operationId,
          );
          if (!mounted || ref.read(activeAccountIdProvider) != accountId) {
            return;
          }
          if (copy == null) {
            messenger.showSnackBar(
              SnackBar(content: Text(l10n.syncProblemUploadFileMissing)),
            );
            return;
          }
          final name = safeFileName(copy.fileName);
          final saved = await downloads.withExportCopy(
            accountId,
            copy.file,
            name,
            (file) async {
              if (!mounted || ref.read(activeAccountIdProvider) != accountId) {
                return false;
              }
              return await files.saveAs(
                file,
                fileName: name,
                mimeType: copy.mimeType ?? 'application/octet-stream',
                origin: origin,
              );
            },
          );
          if (saved && mounted) {
            messenger.showSnackBar(
              SnackBar(content: Text(l10n.attachmentSaved)),
            );
          }
        },
        action: 'Saving a queued upload copy',
        messenger: messenger,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resending(
    Future<void> Function(TaskRepository repository) action,
  ) async {
    final repository = ref.read(taskRepositoryProvider);
    if (repository == null) return;
    setState(() => _busy = true);
    try {
      await saveLocalChange(
        context,
        () => action(repository),
        action: 'Sending a sync problem again',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final problem = widget.problem;
    final enabled = !_busy && ref.watch(taskRepositoryProvider) != null;
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: colors.onErrorContainer,
    );
    return StatusCard(
      icon: Icons.sync_problem,
      title: problem.taskTitle,
      body: describeSyncProblem(
        l10n,
        problem,
        projectName: (id) =>
            ref.read(projectByIdProvider(id))?.displayTitle(l10n),
      ),
      footnote: isJustNow(problem.failedAt, now: widget.now)
          ? l10n.syncProblemFailedJustNow
          : l10n.syncProblemFailedAt(
              formatRelativeTime(l10n, problem.failedAt, now: widget.now),
            ),
      background: colors.errorContainer,
      foreground: colors.onErrorContainer,
      action: Wrap(
        spacing: 4,
        alignment: WrapAlignment.end,
        children: switch (problem.failure) {
          DescriptionConflict() => [
            TextButton.icon(
              onPressed: enabled
                  ? () => unawaited(_compareDescriptions())
                  : null,
              style: buttonStyle,
              icon: const Icon(Icons.compare_arrows),
              label: Text(l10n.syncProblemCompare),
            ),
          ],
          final failure when isRecurringScheduleConflict(failure) => [
            TextButton(
              onPressed: enabled ? () => unawaited(_discard()) : null,
              style: buttonStyle,
              child: Text(l10n.syncProblemDiscard),
            ),
            // Dates and reminders alone belong to the previous occurrence.
            if (!heldBody(problem.changes ?? const TaskChanges()).isEmpty)
              TextButton(
                onPressed: enabled ? () => unawaited(_keepHeld()) : null,
                style: buttonStyle,
                child: Text(l10n.syncProblemKeepMine),
              ),
          ],
          _ => [
            if (problem.kind == OutboxOperationKind.uploadAttachment &&
                uploadProblemReason(problem.failure) !=
                    UploadProblemReason.fileMissing)
              Builder(
                builder: (buttonContext) => TextButton.icon(
                  onPressed: enabled
                      ? () => unawaited(_saveUpload(buttonContext))
                      : null,
                  style: buttonStyle,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(l10n.attachmentSaveToDevice),
                ),
              ),
            TextButton(
              onPressed: enabled ? () => unawaited(_confirmDiscard()) : null,
              style: buttonStyle,
              child: Text(l10n.syncProblemDiscard),
            ),
            if (_retryable(problem))
              TextButton.icon(
                onPressed: enabled ? () => unawaited(_retry()) : null,
                style: buttonStyle,
                icon: const Icon(Icons.refresh),
                label: Text(l10n.retry),
              ),
          ],
        },
      ),
    );
  }
}

/// An unconfirmed task create cannot be checked again. An upload whose
/// stored copy is gone fails again at once; a description conflict is
/// resolved by choosing a version.
bool _retryable(SyncProblem problem) =>
    problem.failure is! DescriptionConflict &&
    !isRecurringScheduleConflict(problem.failure) &&
    !(problem.kind == OutboxOperationKind.createTask &&
        isUnconfirmedWrite(problem.failure)) &&
    (problem.kind != OutboxOperationKind.uploadAttachment ||
        uploadProblemReason(problem.failure) !=
            UploadProblemReason.fileMissing);
