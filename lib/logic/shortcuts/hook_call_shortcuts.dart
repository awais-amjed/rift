import 'dart:async';

import 'package:flutter/widgets.dart';

import '../cubits/app/app_cubit.dart';
import '../cubits/livekit/livekit_cubit.dart';
import '../ptt/key_hook.dart';
import 'call_shortcut_actions.dart';
import 'call_shortcut_listener.dart';
import 'hook_key_state.dart';

/// The call shortcuts from the runner's hook (`KeyHook`), whichever window
/// has focus.
///
/// On Windows the hook hears a press with Rift in front too, so while this
/// runs the window's own key handler leaves the call shortcuts alone: a press
/// heard twice would mute and unmute at once. Like push-to-talk's, the hook
/// passes every key on, so the app in front still gets it.
///
/// On a Mac it is the other way round ([leavesFrontToWindow]): with Rift in
/// front the window acts and this does not. macOS can leave a tap in place
/// that hears nothing (Input Monitoring taken away, or given and not yet in
/// force), and the window standing down for it would leave the shortcuts dead
/// in Rift too.
class HookCallShortcuts {
  final AppCubit _app;
  final LiveKitCubit _liveKit;
  final HookKeyState _keys = HookKeyState();
  StreamSubscription<HookKey>? _sub;

  /// Whether presses made with Rift in front are the window's to act on.
  final bool leavesFrontToWindow;

  HookCallShortcuts(
    this._app,
    this._liveKit, {
    this.leavesFrontToWindow = false,
  });

  void start() {
    _sub = KeyHook.keys.listen((key) {
      final action = _keys.onKey(key, _app.state.callShortcuts);
      // The press that picks a shortcut in Settings is not one to act on;
      // the key state above still saw it, so its release lines up.
      if (action == null || CallShortcutListener.capturing) return;
      if (leavesFrontToWindow && _inFront) return;
      runCallShortcut(action, _liveKit);
    });
  }

  static bool get _inFront =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> dispose() async => _sub?.cancel();
}
