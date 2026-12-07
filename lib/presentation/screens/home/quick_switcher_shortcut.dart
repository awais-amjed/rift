import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Binds Ctrl/⌘+K to the quick switcher across the whole home screen.
///
/// Both modifiers are bound on every platform rather than branching: a user
/// coming from a Mac will reach for ⌘ on Linux, and nothing else in the app
/// claims either combination.
///
/// It hears the keyboard itself rather than through focus: bound to focus
/// (`CallbackShortcuts`), it worked only while a field on the home screen
/// held it, so with no channel open, in a channel you cannot write in, or
/// after any click (the app's `KeyboardDismisser` drops focus) the key did
/// nothing (Dec 7 2026, on a Mac). It stays quiet while anything covers the
/// home screen, a dialog or another page, as the focus-bound one did.
class QuickSwitcherShortcut extends StatefulWidget {
  /// Opens the switcher: `openQuickSwitcher`, as the jump field does.
  final void Function(BuildContext context) open;
  final Widget child;

  const QuickSwitcherShortcut({
    super.key,
    required this.open,
    required this.child,
  });

  @override
  State<QuickSwitcherShortcut> createState() => _QuickSwitcherShortcutState();
}

class _QuickSwitcherShortcutState extends State<QuickSwitcherShortcut> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyK) {
      return false;
    }
    // Ctrl or ⌘ alone, as `SingleActivator` matched it: with Shift or Alt as
    // well it is some other key.
    final keys = HardwareKeyboard.instance;
    if (!(keys.isControlPressed || keys.isMetaPressed) ||
        keys.isShiftPressed ||
        keys.isAltPressed) {
      return false;
    }
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    widget.open(context);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
