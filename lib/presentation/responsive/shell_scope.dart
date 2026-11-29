import 'package:flutter/widgets.dart';

import '../../data/enums/layout_mode.dart';

/// The current [LayoutMode], whether each side pane is showing, and the one
/// way to toggle them.
///
/// A pane's openness comes from two different places depending on where it is
/// mounted, and nothing below this should have to know which. **Docked**, it
/// is a saved preference in `AppCubit` — the user chose to work without a
/// member list and expects that to survive a restart. **Overlaid**, it is
/// throwaway state that always starts closed, because a drawer that restored
/// itself open would cover the app on launch, and because narrowing the window
/// for a moment must not overwrite a preference chosen for a wide one.
///
/// So the header's show buttons and the channel list all call
/// [toggleSidebar] / [toggleMembers] / [dismissOverlays] and let the shell
/// decide which of the two it means.
class ShellScope extends InheritedWidget {
  final LayoutMode mode;

  /// Whether each pane is showing, already resolved for [mode].
  final bool sidebarOpen;
  final bool membersOpen;

  /// An idle, focused stream with both panes hidden: the workspace drops its
  /// gutter, the content panel its corners, and the show buttons step out, so
  /// the stream runs to the window's edge. Any pointer movement ends it.
  final bool immersive;

  final VoidCallback toggleSidebar;
  final VoidCallback toggleMembers;

  /// Closes whatever is overlaid, and does nothing to a docked pane. Called
  /// on the scrim and after navigating, where the point is to get out of the
  /// way rather than to change a preference.
  final VoidCallback dismissOverlays;

  const ShellScope({
    super.key,
    required this.mode,
    required this.sidebarOpen,
    required this.membersOpen,
    this.immersive = false,
    required this.toggleSidebar,
    required this.toggleMembers,
    required this.dismissOverlays,
    required super.child,
  });

  static ShellScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ShellScope>();
    assert(scope != null, 'No ShellScope above this widget');
    return scope!;
  }

  /// For widgets that are also used outside the home shell — settings and the
  /// onboarding flow build their own layout and have no panes to toggle.
  static ShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellScope>();

  @override
  bool updateShouldNotify(ShellScope old) =>
      mode != old.mode ||
      sidebarOpen != old.sidebarOpen ||
      membersOpen != old.membersOpen ||
      immersive != old.immersive;
}

/// Hands everything below it the window's [LayoutMode], and tells a widget
/// only when the mode itself changes.
///
/// `MediaQuery.sizeOf` tells its readers of every change of size, and a window
/// dragged wider changes size on every step. Read that way, the mode rebuilt
/// every widget that asked for it — the channel list, each message's
/// selection area, every row and button — on every step of a resize, and on
/// Windows each step waits for its frame, so the window's edge trailed the
/// pointer while an empty Flutter app kept up. Around the app's navigator
/// (`main.dart`), so pages, dialogs and overlays all read it.
class LayoutModeScope extends StatelessWidget {
  final Widget child;

  const LayoutModeScope({super.key, required this.child});

  @override
  Widget build(BuildContext context) => _LayoutModeScope(
    mode: LayoutMode.forWidth(MediaQuery.sizeOf(context).width),
    child: child,
  );
}

class _LayoutModeScope extends InheritedWidget {
  final LayoutMode mode;

  const _LayoutModeScope({required this.mode, required super.child});

  @override
  bool updateShouldNotify(_LayoutModeScope old) => mode != old.mode;
}

/// [LayoutMode] for the current window, for widgets that only need to know how
/// much room they have and have no interest in the panes.
///
/// From [LayoutModeScope] rather than the shell, so it works on every screen —
/// settings and onboarding included — and rebuilds a widget only when the mode
/// changes. Without a scope above (a widget test) it reads the media query.
extension LayoutModeContext on BuildContext {
  LayoutMode get layoutMode =>
      dependOnInheritedWidgetOfExactType<_LayoutModeScope>()?.mode ??
      LayoutMode.forWidth(MediaQuery.sizeOf(this).width);
}
