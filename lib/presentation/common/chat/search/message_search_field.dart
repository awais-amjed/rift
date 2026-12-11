import 'package:material_ui/material_ui.dart';

import '../../../../data/constants.dart';
import '../../../theme/app_text.dart';
import '../../../theme/theme_context.dart';
import '../../context_menu/text_field_context_menu.dart';
import '../../tap_to_focus.dart';

/// The search panel's field: focused as the panel opens, so Ctrl+F and type
/// is all it takes, and starting with whatever was searched last.
///
/// The whole box takes the click, magnifier and padding too (`TapToFocus`).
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
  void initState() {
    super.initState();
    // The ring follows focus, as the other search fields' does.
    _focusNode.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _changed(String value) {
    widget.onChanged(value);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return TapToFocus(
      focusNode: _focusNode,
      child: Container(
        height: K.fieldHeight,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: theme.bgTertiary,
          borderRadius: BorderRadius.circular(K.radiusRow),
          border: Border.all(
            color: _focusNode.hasFocus
                ? theme.primary.withValues(alpha: 0.55)
                : theme.borderPrimary,
          ),
        ),
        child: Row(
          spacing: 8,
          children: [
            Icon(
              Icons.search_rounded,
              size: K.iconRow,
              color: theme.textQuaternary,
            ),
            Expanded(
              child: TextField(
                contextMenuBuilder: TextFieldContextMenu.builder,
                autofocus: true,
                controller: _controller,
                focusNode: _focusNode,
                onChanged: _changed,
                style: AppText.secondary.copyWith(color: theme.textPrimary),
                cursorColor: theme.primary,
                cursorWidth: 1.5,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: 'Search messages…',
                  hintStyle: AppText.secondary.copyWith(
                    color: theme.textQuaternary,
                  ),
                ),
              ),
            ),
            if (_controller.text.isNotEmpty)
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () {
                    _controller.clear();
                    _changed('');
                    _focusNode.requestFocus();
                  },
                  child: Icon(
                    Icons.close_rounded,
                    size: K.iconInline,
                    color: theme.textQuaternary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
