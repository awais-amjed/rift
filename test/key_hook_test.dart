import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/call_shortcuts.dart';
import 'package:rift/data/classes/key_shortcut.dart';
import 'package:rift/logic/ptt/key_hook.dart';
import 'package:rift/logic/ptt/mouse_button_bind.dart';

/// The runner keeps one sink for `rift/ptt_keys`. A second
/// `receiveBroadcastStream` on it would take the sink over, and push-to-talk
/// or the call shortcuts would quietly stop hearing keys in the background.
void main() {
  test('only KeyHook opens the ptt channel', () {
    final opening = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => f.readAsStringSync().contains("'rift/ptt_keys'"))
        .map((f) => f.path.replaceAll(r'\', '/'))
        .toList();
    expect(opening, ['lib/logic/ptt/key_hook.dart']);
  });

  group('the hooks the runner keeps in', () {
    final f9 = LogicalKeyboardKey.f9.keyId;
    final mouse4 = MouseButtonBind.keyIdFor(kBackMouseButton);
    const none = CallShortcuts();
    final muteKeys = const CallShortcuts().withKeys(
      CallShortcut.mute,
      KeyShortcut(keyId: LogicalKeyboardKey.f8.keyId),
    );

    test('none with nothing bound', () {
      expect(
        hooksWantedFor(pushToTalk: false, pushToTalkKeyId: f9, calls: none),
        (keyboard: false, mouse: false),
      );
      expect(
        hooksWantedFor(pushToTalk: true, pushToTalkKeyId: null, calls: none),
        (keyboard: false, mouse: false),
      );
    });

    test('the keyboard for a key, the mouse only for a button', () {
      expect(
        hooksWantedFor(pushToTalk: true, pushToTalkKeyId: f9, calls: none),
        (keyboard: true, mouse: false),
      );
      expect(
        hooksWantedFor(pushToTalk: true, pushToTalkKeyId: mouse4, calls: none),
        (keyboard: false, mouse: true),
      );
      expect(
        hooksWantedFor(
          pushToTalk: false,
          pushToTalkKeyId: mouse4,
          calls: muteKeys,
        ),
        (keyboard: true, mouse: false),
      );
    });
  });

  group('what the runners send', () {
    test('a Windows key, as it came', () {
      expect(
        KeyHook.read({'vk_code': 0x78, 'is_down': true, 'by_check': false}),
        (vk: 0x78, down: true, byCheck: false),
      );
    });

    test('a Mac key, in the Windows code for the same logical key', () {
      // kVK_ANSI_Q on AZERTY types a: Flutter's A.
      expect(
        KeyHook.read({
          'key_code': 0x0c,
          'plain': 0x61,
          'shifted': 0x41,
          'dead': 0,
          'is_down': false,
          'by_check': true,
        }),
        (vk: 0x41, down: false, byCheck: true),
      );
    });

    test('a Mac mouse button', () {
      expect(KeyHook.read({'button': 3, 'is_down': true, 'by_check': false}), (
        vk: 0x05,
        down: true,
        byCheck: false,
      ));
    });

    test('a Mac key Windows has no code for, and the access news, are not '
        'keys', () {
      expect(
        KeyHook.read({
          'key_code': 0x21,
          'plain': 0xfc,
          'shifted': 0xdc,
          'dead': 0,
          'is_down': true,
          'by_check': false,
        }),
        isNull,
      );
      expect(KeyHook.read({'access': true}), isNull);
    });
  });

  group('when a Mac asks for Input Monitoring', () {
    const none = (keyboard: false, mouse: false);
    const keys = (keyboard: true, mouse: false);
    const button = (keyboard: false, mouse: true);

    test('when the first key or button is set', () {
      expect(shouldAskForHook(before: none, now: keys), isTrue);
      expect(shouldAskForHook(before: none, now: button), isTrue);
    });

    test('not when one was set already, nor when they go', () {
      expect(shouldAskForHook(before: keys, now: button), isFalse);
      expect(shouldAskForHook(before: keys, now: none), isFalse);
      expect(shouldAskForHook(before: none, now: none), isFalse);
    });
  });
}
