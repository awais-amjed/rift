import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/classes/call_shortcuts.dart';
import 'mac_key_codes.dart';
import 'mouse_button_bind.dart';

/// One key or mouse button the runner's hook saw go down or up, by the Win32
/// virtual-key code Windows gives it; a Mac's keys are turned into the same
/// codes ([macHookVk]). [byCheck] is a release the hook's held-key check
/// decided on, not a key-up it saw.
typedef HookKey = ({int vk, bool down, bool byCheck});

/// Every key and button pressed anywhere, whichever window has focus: from
/// the low-level hooks in the Windows runner (`global_key_hook.cpp`), or the
/// event tap in the Mac runner (`RiftKeyHook.m`) once Input Monitoring is
/// allowed.
///
/// The one place that opens `rift/ptt_keys`. The runner keeps a single sink
/// for it, so a second `receiveBroadcastStream` takes the sink over, and the
/// first listener hears nothing more; cancelling either stops the hook for
/// both. Push-to-talk and the call shortcuts both listen here instead.
/// `test/key_hook_test.dart` fails on anything else naming the
/// channel.
abstract final class KeyHook {
  static const EventChannel _channel = EventChannel('rift/ptt_keys');

  /// Opened on first listen. Broadcast: one native subscription, shared by
  /// [keys] and [accessChanges].
  static final Stream<dynamic> _events = _channel.receiveBroadcastStream();

  static final Stream<HookKey> keys = _events
      .map(read)
      .where((key) => key != null)
      .cast<HookKey>();

  /// Input Monitoring given or taken away, as the Mac runner finds it: it
  /// looks every few seconds while a hook is wanted, since the switch is in
  /// System Settings, with Rift in the background.
  /// On macOS 27.2 a running Rift's answer did not change until it
  /// restarted (Dec 2 2026), so in practice this reports the start.
  static final Stream<bool> accessChanges = _events
      .where((event) => event is Map && event['access'] is bool)
      .map((event) => (event as Map)['access'] as bool);

  static const MethodChannel _hooks = MethodChannel('rift/ptt_hooks');

  /// Which of the runner's hooks to keep in ([hooksWantedFor]). Nothing is
  /// hooked until this says so.
  static Future<void> want({required bool keyboard, required bool mouse}) =>
      _hooks.invokeMethod<void>('want', {'keyboard': keyboard, 'mouse': mouse});

  // ── Input Monitoring (macOS) ─────────────────────────────

  /// Whether the user has let Rift hear keys in other apps.
  static Future<bool> access() async =>
      await _hooks.invokeMethod<bool>('access') ?? false;

  /// Shows macOS's own prompt, which it does once in the app's life; after
  /// that it only answers, and [openAccessSettings] is the way back.
  static Future<bool> askAccess() async =>
      await _hooks.invokeMethod<bool>('askAccess') ?? false;

  /// Opens Privacy & Security at Input Monitoring.
  static Future<void> openAccessSettings() =>
      _hooks.invokeMethod<void>('openAccessSettings');

  /// A key from either runner. The Windows one names its code; the Mac's
  /// gives its own key code and what the key types, or a button's number.
  @visibleForTesting
  static HookKey? read(dynamic event) {
    if (event is! Map) return null;
    final down = event['is_down'];
    if (down is! bool) return null;
    final int? vk = switch (event) {
      {'vk_code': final int vk} => vk,
      {
        'key_code': final int code,
        'plain': final int plain,
        'shifted': final int shifted,
        'dead': final int dead,
      } =>
        macHookVk(code, (
          plain: plain,
          shifted: shifted,
          plainDead: dead & 1 != 0,
          shiftedDead: dead & 2 != 0,
        )),
      {'button': final int button} => macButtonVk(button),
      _ => null,
    };
    if (vk == null) return null;
    return (vk: vk, down: down, byCheck: event['by_check'] == true);
  }
}

/// The hooks the runner needs: the keyboard's while push-to-talk is on
/// a key or any call shortcut is set, the mouse's only while push-to-talk is
/// on a mouse button. Windows calls a mouse hook for every move in every app,
/// a game's included, and waits on it, so it is never in for nothing.
({bool keyboard, bool mouse}) hooksWantedFor({
  required bool pushToTalk,
  required int? pushToTalkKeyId,
  required CallShortcuts calls,
}) {
  final talkKey = pushToTalk ? pushToTalkKeyId : null;
  final onMouse = talkKey != null && MouseButtonBind.isMouse(talkKey);
  return (
    keyboard:
        (talkKey != null && !onMouse) ||
        CallShortcut.values.any((action) => calls[action] != null),
    mouse: onMouse,
  );
}

/// Whether the hooks wanted going from [before] to [now] is a key or shortcut
/// being set where none was: when a Mac asks for Input Monitoring, as Linux
/// asks the desktop once a key is set. Never at start, with keys already set:
/// macOS asks only once in the app's life, and Settings has the way back.
bool shouldAskForHook({
  required ({bool keyboard, bool mouse}) before,
  required ({bool keyboard, bool mouse}) now,
}) => !(before.keyboard || before.mouse) && (now.keyboard || now.mouse);
