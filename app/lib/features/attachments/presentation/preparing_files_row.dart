import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';

/// While picked files are copied in, which for a file another app first
/// downloads may take minutes: [label] as a live region over a progress
/// bar, and Cancel, which drops them.
class PreparingFilesRow extends StatelessWidget {
  const new({
    required this.label,
    required this.onCancel,
    this.padding = const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 0),
    super.key,
  });

  final String label;
  final VoidCallback onCancel;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(liveRegion: true, child: Text(label)),
              const SizedBox(height: 6),
              const ExcludeSemantics(child: LinearProgressIndicator()),
            ],
          ),
        ),
        const SizedBox(width: 8),
        TextButton(onPressed: onCancel, child: Text(context.l10n.cancel)),
      ],
    ),
  );
}
