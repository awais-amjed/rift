import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/ptt/mac_key_codes.dart';
import 'package:rift/logic/ptt/mouse_button_bind.dart';
import 'package:rift/logic/ptt/win32_key_codes.dart';

/// Keys from the Mac runner's event tap, which reports a key's position
/// (`kVK_*`) and what it types on the layout, turned into the logical key
/// Flutter stored when the key was picked in the window. If the two ever
/// disagree, push-to-talk works in Rift and silently nowhere else.
void main() {
  MacKeyClues typing(String plain, [String? shifted]) => (
    plain: plain.runes.first,
    shifted: (shifted ?? plain.toUpperCase()).runes.first,
    plainDead: false,
    shiftedDead: false,
  );
  const none = (plain: 0, shifted: 0, plainDead: false, shiftedDead: false);

  int logical(int keyCode, MacKeyClues clues) =>
      macLogicalKeyId(keyCode, clues);

  group('US layout', () {
    test('letters and digits', () {
      expect(logical(0x00, typing('a')), LogicalKeyboardKey.keyA.keyId);
      expect(logical(0x2e, typing('m')), LogicalKeyboardKey.keyM.keyId);
      expect(logical(0x12, typing('1', '!')), LogicalKeyboardKey.digit1.keyId);
      expect(logical(0x1d, typing('0', ')')), LogicalKeyboardKey.digit0.keyId);
    });

    test('symbols and Space', () {
      expect(
        logical(0x29, typing(';', ':')),
        LogicalKeyboardKey.semicolon.keyId,
      );
      expect(
        logical(0x32, typing('`', '~')),
        LogicalKeyboardKey.backquote.keyId,
      );
      expect(logical(0x31, typing(' ', ' ')), LogicalKeyboardKey.space.keyId);
    });

    test('keys with no character go by their code', () {
      expect(logical(0x65, none), LogicalKeyboardKey.f9.keyId);
      expect(logical(0x7a, none), LogicalKeyboardKey.f1.keyId);
      expect(logical(0x24, none), LogicalKeyboardKey.enter.keyId);
      expect(logical(0x35, none), LogicalKeyboardKey.escape.keyId);
      expect(logical(0x57, typing('5')), LogicalKeyboardKey.numpad5.keyId);
    });

    test('each modifier, left and right', () {
      expect(logical(0x37, none), LogicalKeyboardKey.metaLeft.keyId);
      expect(logical(0x36, none), LogicalKeyboardKey.metaRight.keyId);
      expect(logical(0x3a, none), LogicalKeyboardKey.altLeft.keyId);
      expect(logical(0x3d, none), LogicalKeyboardKey.altRight.keyId);
      expect(logical(0x3b, none), LogicalKeyboardKey.controlLeft.keyId);
      expect(logical(0x38, none), LogicalKeyboardKey.shiftLeft.keyId);
    });
  });

  group('other layouts', () {
    test('AZERTY: letters follow the layout, the top row is digits', () {
      // The key where US has Q types A.
      expect(logical(0x0c, typing('a')), LogicalKeyboardKey.keyA.keyId);
      expect(logical(0x00, typing('q')), LogicalKeyboardKey.keyQ.keyId);
      // & plain, 1 with Shift: Flutter calls it 1.
      expect(logical(0x12, typing('&', '1')), LogicalKeyboardKey.digit1.keyId);
    });

    test('Russian: each key is the US key in its place', () {
      expect(logical(0x00, typing('ф', 'Ф')), LogicalKeyboardKey.keyA.keyId);
      expect(
        logical(0x29, typing('ж', 'Ж')),
        LogicalKeyboardKey.semicolon.keyId,
      );
    });

    test('German: ü is its own key, in lower case', () {
      expect(logical(0x21, typing('ü', 'Ü')), 0xfc);
    });

    test('a dead key on a Latin layout counts as no Latin', () {
      // French ^ where US has [: both clues dead, so the US key.
      const caret = (
        plain: 0x5e,
        shifted: 0xa8,
        plainDead: true,
        shiftedDead: true,
      );
      expect(logical(0x21, caret), LogicalKeyboardKey.bracketLeft.keyId);
    });

    test('a key typing nothing gets a code of the Mac plane', () {
      expect(logical(0x34, none), LogicalKeyboardKey.macosPlane | 0x34);
    });
  });

  group('to the Win32 codes the hook matching compares', () {
    test('keys', () {
      expect(macHookVk(0x2e, typing('m')), 0x4D); // VK_M
      expect(macHookVk(0x65, none), 0x78); // VK_F9
      expect(macHookVk(0x29, typing(';', ':')), 0xBA); // VK_OEM_1
      expect(macHookVk(0x31, typing(' ', ' ')), 0x20); // VK_SPACE
    });

    test('modifiers land where HookKeyState looks for them', () {
      expect(macHookVk(0x38, none), 0xA0); // VK_LSHIFT
      expect(macHookVk(0x3c, none), 0xA1); // VK_RSHIFT
      expect(macHookVk(0x3b, none), 0xA2); // VK_LCONTROL
      expect(macHookVk(0x3a, none), 0xA4); // VK_LMENU
      expect(macHookVk(0x37, none), 0x5B); // VK_LWIN
      expect(macHookVk(0x36, none), 0x5C); // VK_RWIN
    });

    test('a key Windows has no code for is heard in the window only', () {
      expect(macHookVk(0x21, typing('ü', 'Ü')), isNull);
    });

    test('the code a picked keybind is matched against agrees', () {
      for (final (keyCode, clues, key) in [
        (0x0c, typing('a'), LogicalKeyboardKey.keyA),
        (0x65, none, LogicalKeyboardKey.f9),
        (0x3d, none, LogicalKeyboardKey.altRight),
      ]) {
        expect(macHookVk(keyCode, clues), win32VkForLogicalKey(key.keyId));
      }
    });

    test('mouse buttons by their number', () {
      expect(macButtonVk(1), 0x02); // VK_RBUTTON
      expect(macButtonVk(2), 0x04); // VK_MBUTTON
      expect(macButtonVk(3), 0x05); // VK_XBUTTON1
      expect(macButtonVk(4), 0x06); // VK_XBUTTON2
      expect(
        macButtonVk(3),
        win32VkForLogicalKey(MouseButtonBind.keyIdFor(kBackMouseButton)),
      );
      expect(macButtonVk(5), isNull);
      expect(macButtonVk(-1), isNull);
    });
  });
}
