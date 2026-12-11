import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_header_button.dart';

/// The conversation header's magnifier, and Ctrl+F (⌘+F on the Mac) for it.
///
/// The key is heard from the keyboard itself, as the quick switcher's is
/// (`QuickSwitcherShortcut`): bound to focus it would do nothing after a
/// click, which drops focus. Only the newest magnifier on screen answers it,
/// so a header built over another opens its own search and not both. It
/// stays quiet while a dialog or another page covers the conversation.
class MessageSearchButton extends StatefulWidget {
  /// Open the search panel, hanging from [anchor].
  final void Function(BuildContext anchor) onOpen;

  const MessageSearchButton({super.key, required this.onOpen});

  @override
  State<MessageSearchButton> createState() => _MessageSearchButtonState();
}

class _MessageSearchButtonState extends State<MessageSearchButton> {
  /// Every magnifier on screen, newest last.
  static final List<_MessageSearchButtonState> _shown = [];

  @override
  void initState() {
    super.initState();
    if (_shown.isEmpty) HardwareKeyboard.instance.addHandler(_onKey);
    _shown.add(this);
  }

  @override
  void dispose() {
    _shown.remove(this);
    if (_shown.isEmpty) HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  static bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyF) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (!(keys.isControlPressed || keys.isMetaPressed) ||
        keys.isShiftPressed ||
        keys.isAltPressed) {
      return false;
    }
    if (_shown.isEmpty) return false;
    final button = _shown.last;
    if (!button.mounted) return false;
    final context = button.context;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    button.widget.onOpen(context);
    return true;
  }

  @override
  Widget build(BuildContext context) => ChatHeaderButton(
    icon: Icons.search_rounded,
    tooltip: 'Search',
    onTap: () => widget.onOpen(context),
  );
}
