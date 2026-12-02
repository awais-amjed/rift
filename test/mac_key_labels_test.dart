import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/key_shortcut.dart';

/// Keys as a Mac names them, in Settings: Apple's symbols, in Apple's order.
void main() {
  test('a shortcut reads as the Mac menus write one', () {
    final mute = KeyShortcut(
      keyId: LogicalKeyboardKey.keyM.keyId,
      ctrl: true,
      shift: true,
    );
    expect(mute.labelOn(mac: true), '⌃⇧M');
    expect(mute.labelOn(mac: false), 'Ctrl+Shift+M');
    final all = KeyShortcut(
      keyId: LogicalKeyboardKey.f9.keyId,
      ctrl: true,
      alt: true,
      shift: true,
      meta: true,
    );
    expect(all.labelOn(mac: true), '⌃⌥⇧⌘F9');
  });

  test('keys a Mac keyboard names its own way', () {
    expect(
      KeyShortcut(
        keyId: LogicalKeyboardKey.enter.keyId,
        meta: true,
      ).labelOn(mac: true),
      '⌘Return',
    );
    expect(
      KeyShortcut.macKeyName(LogicalKeyboardKey.altRight),
      '⌥ Right Option',
    );
    expect(KeyShortcut.macKeyName(LogicalKeyboardKey.backspace), 'Delete');
    expect(KeyShortcut.macKeyName(LogicalKeyboardKey.keyA), isNull);
  });
}
