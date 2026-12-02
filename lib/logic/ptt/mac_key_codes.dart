import 'package:flutter/services.dart';

import 'mouse_button_bind.dart';
import 'win32_key_codes.dart';

/// What a key types on the Mac's current layout, as the runner's event tap
/// reads it (`RiftKeyHook.m`, `UCKeyTranslate`): the character with no
/// modifier and with Shift, 0 for none. A dead key (´ on many layouts) is
/// read by pressing it twice, and marked.
typedef MacKeyClues = ({
  int plain,
  int shifted,
  bool plainDead,
  bool shiftedDead,
});

/// The Win32 virtual-key code a key from the Mac runner's tap stands for, so
/// the Mac's keys go through the same matching as the Windows hook's
/// ([win32VkForLogicalKey], `HookKeyState`). Null for a key the hook cannot
/// name there either (an ü), which then works only in the window, as on
/// Windows.
int? macHookVk(int keyCode, MacKeyClues clues) =>
    win32VkForLogicalKey(macLogicalKeyId(keyCode, clues));

/// The same for a mouse button, by the number macOS gives it (0 left, 1
/// right, 2 middle, 3 and 4 the side buttons). Flutter's button bit on the
/// Mac is `1 << number` (`NSEvent.pressedMouseButtons`), so a button picked
/// in the window is the one the tap reports.
int? macButtonVk(int number) {
  if (number < 0 || number > 31) return null;
  return win32VkForLogicalKey(MouseButtonBind.keyIdFor(1 << number));
}

/// The [LogicalKeyboardKey.keyId] Flutter's macOS embedder gives a key, which
/// is what the keybind picker stored, worked out the way it does
/// (`FlutterEmbedderKeyResponder.mm`, `FlutterKeyboardManager.mm`):
///
/// - a key with no character (F9, Return, a modifier) by its key code;
/// - a typewriter key (codes 0x00–0x32) as the letter or digit it types,
///   plain or with Shift, so AZERTY's top row is still 1 to 0;
/// - on a layout with no Latin letters there (Russian, Greek) as the US key
///   in the same place;
/// - anything else as the character it types, in lower case.
///
/// Two departures, both kept on purpose. Flutter reads a symbol key with
/// Shift held as its shifted character (`:` for `;`); this takes the plain
/// one always, so a key's press and release can never disagree. A Windows
/// key-code has no Shift in it either, so a shortcut picked as Shift+`:`
/// is heard in the window only, as on Windows. And where a layout types one
/// letter on two keys, or none, Flutter picks one for the whole layout; this
/// looks at one key at a time.
int macLogicalKeyId(int keyCode, MacKeyClues clues) {
  final fixed = kMacOsToLogicalKey[keyCode];
  if (fixed != null) return fixed.keyId;
  if (keyCode <= _lastTypewriterKey) {
    for (final (char, dead) in [
      (clues.plain, clues.plainDead),
      (clues.shifted, clues.shiftedDead),
    ]) {
      if (!dead && _isLetterOrDigit(char)) return char;
    }
    final latin =
        _isEascii(clues.plain, clues.plainDead) ||
        _isEascii(clues.shifted, clues.shiftedDead);
    final us = _usLayout[keyCode];
    if (!latin && us != null) return us;
  }
  if (clues.plain != 0) {
    return LogicalKeyboardKey.unicodePlane |
        (_toLower(clues.plain) & LogicalKeyboardKey.valueMask);
  }
  return LogicalKeyboardKey.macosPlane | keyCode;
}

/// The typewriter keys: letters, digits and symbols (`keyCodeToPhysicalKey`).
const _lastTypewriterKey = 0x32;

bool _isLetterOrDigit(int char) =>
    (char >= 0x61 && char <= 0x7a) || (char >= 0x30 && char <= 0x39);

/// Flutter's test for a Latin layout: a key typing nothing counts as one.
bool _isEascii(int char, bool dead) => char < 256 && !dead;

/// Flutter's `toLower`: ASCII and Latin-1 only, whatever the locale. Its
/// range takes × (0xd7) to ÷ too; kept, since the point is to agree with it.
int _toLower(int char) {
  if (char >= 0x41 && char <= 0x5a) return char + 0x20;
  if (char >= 0xc0 && char <= 0xde) return char + 0x20;
  return char;
}

/// The US layout's character on each typewriter key (Flutter's
/// `kLayoutGoals`), for layouts whose own characters are not Latin.
const Map<int, int> _usLayout = {
  0x31: 0x20, // Space
  0x27: 0x22, // Quote
  0x2b: 0x2c, // Comma
  0x1b: 0x2d, // Minus
  0x2f: 0x2e, // Period
  0x2c: 0x2f, // Slash
  0x1d: 0x30, 0x12: 0x31, 0x13: 0x32, 0x14: 0x33, 0x15: 0x34, // 0–4
  0x17: 0x35, 0x16: 0x36, 0x1a: 0x37, 0x1c: 0x38, 0x19: 0x39, // 5–9
  0x29: 0x3b, // Semicolon
  0x18: 0x3d, // Equal
  0x21: 0x5b, // BracketLeft
  0x2a: 0x5c, // Backslash
  0x1e: 0x5d, // BracketRight
  0x32: 0x60, // Backquote
  0x00: 0x61, 0x0b: 0x62, 0x08: 0x63, 0x02: 0x64, 0x0e: 0x65, // a–e
  0x03: 0x66, 0x05: 0x67, 0x04: 0x68, 0x22: 0x69, 0x26: 0x6a, // f–j
  0x28: 0x6b, 0x25: 0x6c, 0x2e: 0x6d, 0x2d: 0x6e, 0x1f: 0x6f, // k–o
  0x23: 0x70, 0x0c: 0x71, 0x0f: 0x72, 0x01: 0x73, 0x11: 0x74, // p–t
  0x20: 0x75, 0x09: 0x76, 0x0d: 0x77, 0x07: 0x78, 0x10: 0x79, // u–y
  0x06: 0x7a, // z
  0x0a: 0x200000020, // IntlBackslash
};
