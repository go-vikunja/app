import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_logic/vikunja_logic.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/form_parts.dart';
import 'package:vikunja_mobile/features/tasks/application/account_context_providers.dart';
import 'package:vikunja_mobile/features/tasks/presentation/open/task_opener.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/rich_html.dart';
import 'package:vikunja_mobile/features/tasks/presentation/rich_text/rich_link_actions.dart';

/// A form's description as the web wrote it, its links working, under
/// [title], and the way into the description editor, which saves it on its
/// own: [onEdit], null while it cannot be changed, labelled [addLabel]
/// until there is a description and [editLabel] once there is one.
class DescriptionBlock extends ConsumerWidget {
  const new({
    required this.title,
    required this.html,
    required this.addLabel,
    required this.editLabel,
    required this.onEdit,
    super.key,
  });

  final String title;
  final String html;
  final String addLabel;
  final String editLabel;
  final VoidCallback? onEdit;

  void _openTask(WidgetRef ref, int taskId) => unawaited(
    ref.read(taskOpenerProvider).openInActiveAccount(TaskById(taskId)),
  );

  void _openLink(BuildContext context, WidgetRef ref, String href) => unawaited(
    openRichTextLink(
      ref,
      href,
      openTask: (taskId) => _openTask(ref, taskId),
      showMessage: (text) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(text(context.l10n))));
      },
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasDescription = !richDocumentOf(
      html,
      ref.watch(activeLinkBasesProvider),
    ).isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FormSectionTitle(title),
        if (hasDescription)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SelectionArea(
              child: RichHtml(
                html: html,
                onLink: (href) => _openLink(context, ref, href),
                onTaskLink: (taskId) => _openTask(ref, taskId),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: onEdit,
              icon: Icon(hasDescription ? Icons.edit_outlined : Icons.add),
              label: Text(hasDescription ? editLabel : addLabel),
            ),
          ),
        ),
      ],
    );
  }
}
