import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/layout/large_text.dart';
import 'package:vikunja_mobile/app/layout/main_action.dart';

/// The floating button of a page over the shell for a change that needs
/// the server: offline it stays visible but dimmed, with [offlineReason]
/// as its tooltip. Like the screens' main action buttons, from 1.5 times
/// the text size only its icon. While [busy], a spinner named [busyLabel]
/// takes the icon's place.
class OnlineOnlyFab extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.offline,
    required this.offlineReason,
    required this.onPressed,
    this.busy = false,
    this.busyLabel,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool offline;
  final String offlineReason;
  final VoidCallback onPressed;
  final bool busy;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final iconOnly = largeTextOf(context);
    final glyph = busy
        ? SizedBox.square(
            dimension: 24,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Builder(
                builder: (context) => CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: IconTheme.of(context).color,
                  semanticsLabel: busyLabel,
                ),
              ),
            ),
          )
        // Offline the tooltip gives the reason, so the icon keeps the name.
        : Icon(icon, semanticLabel: iconOnly && offline ? label : null);
    final tooltip = offline ? offlineReason : (iconOnly ? label : null);
    final onPressed = offline || busy ? null : this.onPressed;
    final dimmed = offline
        ? offlineFabColors(Theme.of(context).colorScheme)
        : null;
    final elevation = offline ? 0.0 : null;
    return fabSemantics(
      dimmed: offline,
      // Every tab's top route stays below this page with its own button.
      child: iconOnly
          ? FloatingActionButton(
              heroTag: null,
              tooltip: tooltip,
              onPressed: onPressed,
              backgroundColor: dimmed?.background,
              foregroundColor: dimmed?.foreground,
              elevation: elevation,
              child: glyph,
            )
          : FloatingActionButton.extended(
              heroTag: null,
              tooltip: tooltip,
              onPressed: onPressed,
              backgroundColor: dimmed?.background,
              foregroundColor: dimmed?.foreground,
              elevation: elevation,
              icon: glyph,
              label: Text(label),
            ),
    );
  }
}
