import 'package:material_ui/material_ui.dart';

class LoadingPlaceholder extends StatelessWidget {
  const new({required this.label, this.liveRegion = false, super.key});

  final String label;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // One node with the label: on iOS the adaptive spinner drops its
    // semantics label and has no semantics at all.
    return Semantics(
      container: true,
      liveRegion: liveRegion,
      label: label,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator.adaptive(),
              const SizedBox(height: 16),
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
