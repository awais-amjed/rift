import 'package:material_ui/material_ui.dart';

import '../../theme/app_text.dart';
import '../../theme/theme_context.dart';
import '../context_menu/text_field_context_menu.dart';

/// The text of a search box, with no box of its own: the part every search
/// draws the same, whatever it sits in.
///
/// It types at [AppText.input], the size of the composer and every form
/// field. A bare `TextField` takes no size from the theme, and each search
/// once chose its own, so most typed a step smaller than anything else in the
/// app (`test/search_field_size_test.dart`). A boxed search uses [SearchPill];
/// a search that is a row of a panel, like the emoji picker's, uses this.
class SearchTextField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;

  const SearchTextField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return TextField(
      contextMenuBuilder: TextFieldContextMenu.builder,
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: AppText.input.copyWith(color: theme.textPrimary),
      cursorColor: theme.primary,
      cursorWidth: 1.5,
      decoration: InputDecoration(
        isDense: true,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
        hintText: hint,
        hintStyle: AppText.input.copyWith(color: theme.textQuaternary),
      ),
    );
  }
}
