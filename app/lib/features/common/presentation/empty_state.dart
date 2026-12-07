import 'package:material_ui/material_ui.dart';

class EmptyState extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    this.isScreenTitle = false,
    this.compact = false,
    this.action,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;

  /// Whether [title] is the title of a screen without an app bar: a level-1
  /// heading that also names the route on Android, as an app bar's title
  /// does. Otherwise a level-2 heading.
  final bool isScreenTitle;

  /// Smaller, for a list that is empty below the rest of its page rather
  /// than in the page's place.
  final bool compact;

  /// Below [body], e.g. a button that fills what is empty.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(16, 24, 16, 8)
          : const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Icon(icon, size: compact ? 40 : 56, color: colors.primary),
          ),
          SizedBox(height: compact ? 12 : 16),
          Semantics(
            header: true,
            headingLevel: isScreenTitle ? 1 : 2,
            namesRoute: isScreenTitle
                ? switch (theme.platform) {
                    TargetPlatform.iOS || TargetPlatform.macOS => null,
                    _ => true,
                  }
                : null,
            child: Text(
              title,
              style: compact
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(height: compact ? 4 : 8),
          Text(
            body,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          if (action case final action?) ...[
            SizedBox(height: compact ? 12 : 24),
            action,
          ],
        ],
      ),
    );
  }
}
