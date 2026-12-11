import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../common/search_field/search_pill.dart';

/// "Find a clip", at the top of the soundboard.
///
/// A board holds up to 48 clips, and what somebody wants from it is one name,
/// quickly: typing three letters beats scrolling a list taller than the card.
/// It filters on every keystroke, since the clips are already here.
class SoundboardSearchField extends StatefulWidget {
  final ValueChanged<String> onChanged;

  /// A thumb's box on a phone, a pointer's on desktop.
  final bool compact;

  const SoundboardSearchField({
    super.key,
    required this.onChanged,
    this.compact = false,
  });

  /// Shorter than a form's field: it sits in a small card above rows of 36.
  static const double _height = 34;

  @override
  State<SoundboardSearchField> createState() => _SoundboardSearchFieldState();
}

class _SoundboardSearchFieldState extends State<SoundboardSearchField> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SearchPill(
      controller: _controller,
      focusNode: _focusNode,
      hint: 'Find a clip',
      onChanged: widget.onChanged,
      clearTooltip: 'Clear',
      height: widget.compact ? K.fieldHeight : SoundboardSearchField._height,
    );
  }
}
