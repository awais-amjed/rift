import 'package:material_ui/material_ui.dart';

import '../../../data/constants.dart';
import '../../theme/theme_context.dart';
import '../tap_to_focus.dart';
import 'search_text_field.dart';

/// A search box: a magnifier, the text, and a clear cross once something is
/// typed, in a box whose edge lights while it has focus.
///
/// The box is the tap target, magnifier and padding too (`TapToFocus`). The
/// ring and the cross follow the [focusNode] and [controller] themselves, so
/// whoever owns them needs no `setState` for either.
class SearchPill extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  /// What the cross does. Without one it empties the field, says so through
  /// [onChanged], and keeps the focus for the next search.
  final VoidCallback? onClear;

  /// Read out over the cross, when it says more than it shows.
  final String? clearTooltip;

  /// Shorter than [K.fieldHeight] where the rows around it are.
  final double height;

  /// Filled with the hover tint, for a box on a surface that is itself inset
  /// (`bgTertiary`), where an inset fill would not show as a box.
  final bool onInset;

  const SearchPill({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    this.onChanged,
    this.autofocus = false,
    this.onClear,
    this.clearTooltip,
    this.height = K.fieldHeight,
    this.onInset = false,
  });

  void _clear() {
    controller.clear();
    onChanged?.call('');
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return TapToFocus(
      focusNode: focusNode,
      child: ListenableBuilder(
        listenable: Listenable.merge([focusNode, controller]),
        builder: (context, _) => _box(context),
      ),
    );
  }

  Widget _box(BuildContext context) {
    final theme = context.theme;
    final cross = Icon(
      Icons.close_rounded,
      size: K.iconInline,
      color: theme.textQuaternary,
    );
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: onInset ? theme.bgHover : theme.bgTertiary,
        borderRadius: BorderRadius.circular(K.radiusRow),
        border: Border.all(
          color: focusNode.hasFocus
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
            child: SearchTextField(
              controller: controller,
              focusNode: focusNode,
              hint: hint,
              onChanged: onChanged,
              autofocus: autofocus,
            ),
          ),
          if (controller.text.isNotEmpty)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: onClear ?? _clear,
                child: switch (clearTooltip) {
                  final message? => Tooltip(message: message, child: cross),
                  null => cross,
                },
              ),
            ),
        ],
      ),
    );
  }
}
