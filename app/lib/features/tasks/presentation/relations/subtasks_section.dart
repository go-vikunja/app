import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/form_parts.dart';
import 'package:vikunja_mobile/features/common/presentation/section_card.dart';
import 'package:vikunja_mobile/features/common/presentation/section_semantics.dart';
import 'package:vikunja_mobile/features/tasks/presentation/details/detail_section_header.dart';
import 'package:vikunja_mobile/features/tasks/presentation/relations/relation_row.dart';
import 'package:vikunja_mobile/features/tasks/presentation/task_row.dart';

/// The subtasks with their done controls and, as the card's last row, a
/// field that adds one, alone while there is none; the field stays focused
/// for the next. Without [onAdd] (no account) the field is left out and
/// the controls only show, as they do for a subtask that [isReadOnly] says
/// the user may not change.
class SubtasksSection extends StatefulWidget {
  const new({
    required this.subtasks,
    required this.onOpen,
    this.onDoneChanged,
    this.isReadOnly,
    this.onRemove,
    this.onAdd,
    this.projectTitleOf,
    this.onFocused,
    super.key,
  });

  final List<Task> subtasks;
  final ValueChanged<Task> onOpen;
  final void Function(Task subtask, {required bool done})? onDoneChanged;
  final bool Function(Task subtask)? isReadOnly;
  final ValueChanged<Task>? onRemove;

  /// True when the subtask was added; it reports a failure itself.
  final Future<bool> Function(String title)? onAdd;

  /// The project title to show for a subtask, null for none.
  final String? Function(Task subtask)? projectTitleOf;

  /// Called when the add field gets the focus.
  final VoidCallback? onFocused;

  @override
  State<SubtasksSection> createState() => _SubtasksSectionState();
}

class _SubtasksSectionState extends State<SubtasksSection>
    with AutomaticKeepAliveClientMixin {
  final _title = TextEditingController();
  final _focus = FocusNode();
  bool _adding = false;

  // The sheet's list drops a section that scrolls far away; the field
  // keeps it only while focused, and a drag takes the focus.
  @override
  bool get wantKeepAlive => _adding || _title.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _title.addListener(_onTitleChanged);
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _title.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focus.hasFocus) widget.onFocused?.call();
  }

  void _onTitleChanged() {
    setState(() {});
    updateKeepAlive();
  }

  Future<void> _add() async {
    final onAdd = widget.onAdd;
    final title = _title.text.trim();
    if (onAdd == null || title.isEmpty || _adding) return;
    setState(() => _adding = true);
    updateKeepAlive();
    final added = await onAdd(title);
    if (!mounted) return;
    setState(() => _adding = false);
    updateKeepAlive();
    if (added) _title.clear();
    _focus.requestFocus();
  }

  Widget _doneControl(Task subtask) {
    final onDoneChanged = widget.onDoneChanged;
    final readOnly = widget.isReadOnly?.call(subtask) ?? false;
    return TaskDoneControl(
      done: subtask.done,
      onChanged: onDoneChanged == null || readOnly
          ? null
          : (done) => onDoneChanged(subtask, done: done),
      readOnly: readOnly,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final subtasks = widget.subtasks;
    final done = subtasks.where((task) => task.done).length;
    final onRemove = widget.onRemove;
    final canAdd = !_adding && _title.text.trim().isNotEmpty;
    return SectionSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DetailSectionHeader(
            title: l10n.taskDetailSubtasks,
            trailing: subtasks.isEmpty
                ? null
                : Text(l10n.taskDetailSubtasksDone(done, subtasks.length)),
          ),
          if (subtasks.isNotEmpty || widget.onAdd != null)
            SectionCard(
              children: [
                for (final subtask in subtasks)
                  RelationRow(
                    key: ValueKey(subtask.id),
                    task: subtask,
                    projectTitle: widget.projectTitleOf?.call(subtask),
                    leading: _doneControl(subtask),
                    onOpen: () => widget.onOpen(subtask),
                    onRemove: onRemove == null ? null : () => onRemove(subtask),
                  ),
                if (widget.onAdd != null)
                  Padding(
                    // Keeps the typed title and the focus while rows above
                    // come or go.
                    key: const ValueKey('add subtask'),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: TextField(
                      controller: _title,
                      focusNode: _focus,
                      textInputAction: TextInputAction.done,
                      textCapitalization: TextCapitalization.sentences,
                      inputFormatters: [
                        CodePointLimitFormatter(Task.maxTitleLength),
                      ],
                      decoration: InputDecoration(
                        // As the other sections' "+ Add …" rows.
                        border: InputBorder.none,
                        labelText: l10n.taskDetailAddSubtask,
                        labelStyle: TextStyle(color: colors.primary),
                        prefixIcon: Icon(Icons.add, color: colors.primary),
                        suffixIcon: IconButton(
                          onPressed: canAdd ? () => unawaited(_add()) : null,
                          tooltip: l10n.taskDetailAddSubtask,
                          icon: const Icon(Icons.keyboard_return),
                        ),
                      ),
                      // Keeps the keyboard up for the next subtask; Done on an
                      // empty field closes it.
                      onEditingComplete: () {
                        if (_title.text.trim().isEmpty) _focus.unfocus();
                      },
                      onSubmitted: (_) => unawaited(_add()),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
