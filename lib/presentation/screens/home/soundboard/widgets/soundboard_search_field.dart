import 'package:material_ui/material_ui.dart';

import '../../../../../data/constants.dart';
import '../../../../common/context_menu/text_field_context_menu.dart';
import '../../../../common/tap_to_focus.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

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
    final style = widget.compact ? AppText.input : AppText.secondary;

    return TapToFocus(
      focusNode: _focusNode,
      child: Container(
        height: widget.compact ? K.fieldHeight : SoundboardSearchField._height,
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
                controller: _controller,
                focusNode: _focusNode,
                onChanged: _changed,
                style: style.copyWith(color: theme.textPrimary),
                cursorColor: theme.primary,
                cursorWidth: 1.5,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: 'Find a clip',
                  hintStyle: style.copyWith(color: theme.textQuaternary),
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
                  },
                  child: Tooltip(
                    message: 'Clear',
                    child: Icon(
                      Icons.close_rounded,
                      size: K.iconInline,
                      color: theme.textQuaternary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
