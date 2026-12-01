import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/theme/hex_color.dart';

/// A label's colour as a dot, an outlined ring without one; only
/// decoration, the title is next to it.
class LabelColorDot extends StatelessWidget {
  const new({required this.hexColor, this.size = 16, super.key});

  final String hexColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = parseHexColor(hexColor);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: color == null ? colors.outline : colors.outlineVariant,
          ),
        ),
      ),
    );
  }
}

/// A label's colour in a chip, among chips of other kinds that show icons:
/// the label icon without a colour.
class LabelChipAvatar extends StatelessWidget {
  const new({required this.hexColor, super.key});

  final String hexColor;

  @override
  Widget build(BuildContext context) => parseHexColor(hexColor) == null
      ? const Icon(Icons.label_outline)
      : Center(child: LabelColorDot(hexColor: hexColor, size: 12));
}
