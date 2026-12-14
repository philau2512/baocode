import 'package:flutter/material.dart';

import '../../theme/workbench_theme.dart' show themeColors;

/// A GitHub alert (`> [!NOTE]`, `> [!WARNING]`…), as the IDE's chat shows
/// it: a bar of the alert's color along its left, its type above, its text
/// under it in the message's own color — not a quote card.
class MarkdownAlertBlock extends StatelessWidget {
  const MarkdownAlertBlock({
    super.key,
    required this.type,
    required this.style,
    required this.body,
  });

  /// `note`, `tip`, `important`, `warning` or `caution`.
  final String type;

  /// The text's style, which the type's line is set from.
  final TextStyle style;

  final Widget body;

  /// The alert's own color: its type's (`markdownAlert.note.foreground`…,
  /// the registry's for each), which VS Code's markdown alerts paint their
  /// titles and edges in.
  Color get _color => themeColors['markdownAlert.$type.foreground'];

  @override
  Widget build(BuildContext context) {
    final color = _color;
    return Container(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 1, 0, 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            type.toUpperCase(),
            style: style.copyWith(
              color: color,
              fontSize: (style.fontSize ?? 13) - 1,
              fontWeight: FontWeight.w600,
              height: 1.4,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 2),
          body,
        ],
      ),
    );
  }
}
