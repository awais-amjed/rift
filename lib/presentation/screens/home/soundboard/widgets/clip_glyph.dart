import 'package:material_ui/material_ui.dart';

import '../../../../common/emoji_text.dart';

/// A clip's emoji in colour, or ♪ in the text font while it has none.
///
/// ♪ is the soundboard's own mark, not an emoji anybody chose, so it stays
/// type: drawn through [EmojiText] it came out as the colour font's note.
class ClipGlyph extends StatelessWidget {
  final String? emoji;
  final TextStyle style;

  const ClipGlyph(this.emoji, {super.key, required this.style});

  @override
  Widget build(BuildContext context) => switch (emoji) {
    final emoji? => EmojiText(emoji, style: style),
    null => Text('♪', style: style),
  };
}
