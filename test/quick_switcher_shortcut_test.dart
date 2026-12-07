import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:rift/presentation/screens/home/quick_switcher_shortcut.dart';

/// Ctrl/⌘+K opens the quick switcher with nothing focused. Bound to focus it
/// did nothing with no channel open, in a channel you cannot write in, or
/// after a click had dropped focus (Dec 7 2026, on a Mac).
void main() {
  late int opened;

  Future<void> pumpHome(WidgetTester tester) async {
    opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: QuickSwitcherShortcut(
          open: (_) => opened++,
          child: const Scaffold(body: Text('home')),
        ),
      ),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
  }

  Future<void> chord(
    WidgetTester tester,
    List<LogicalKeyboardKey> modifiers,
  ) async {
    for (final m in modifiers) {
      await tester.sendKeyDownEvent(m);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    for (final m in modifiers.reversed) {
      await tester.sendKeyUpEvent(m);
    }
  }

  testWidgets('⌘K and Ctrl+K open it with nothing focused', (tester) async {
    await pumpHome(tester);
    await chord(tester, [LogicalKeyboardKey.metaLeft]);
    await chord(tester, [LogicalKeyboardKey.controlLeft]);
    expect(opened, 2);
  });

  testWidgets('K alone, or with Shift as well, does not', (tester) async {
    await pumpHome(tester);
    await chord(tester, []);
    await chord(tester, [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.shiftLeft,
    ]);
    expect(opened, 0);
  });

  testWidgets('not while a dialog covers the home screen', (tester) async {
    await pumpHome(tester);
    showDialog<void>(
      context: tester.element(find.text('home')),
      builder: (_) => const Text('dialog'),
    );
    await tester.pumpAndSettle();
    await chord(tester, [LogicalKeyboardKey.metaLeft]);
    expect(opened, 0);
  });
}
