import 'package:material_ui/material_ui.dart';

import '../../search_field/search_pill.dart';

/// The search panel's field: focused as the panel opens, so Ctrl+F and type
/// is all it takes, and starting with whatever was searched last.
class MessageSearchField extends StatefulWidget {
  final String initial;
  final ValueChanged<String> onChanged;

  const MessageSearchField({
    super.key,
    required this.initial,
    required this.onChanged,
  });

  @override
  State<MessageSearchField> createState() => _MessageSearchFieldState();
}

class _MessageSearchFieldState extends State<MessageSearchField> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initial.length,
        );
  final FocusNode _focusNode = FocusNode();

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
      hint: 'Search messages…',
      onChanged: widget.onChanged,
      autofocus: true,
    );
  }
}
