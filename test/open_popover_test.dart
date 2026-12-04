import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/services/open_popover.dart';
import 'package:rift/presentation/common/context_menu/context_menu_overlay.dart';

/// A press on the title bar closes an open menu or popover, as a press on its
/// barrier does, and leaves a dialog open.
void main() {
  late BuildContext root;

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [OpenPopoverObserver()],
        home: Builder(
          builder: (context) {
            root = context;
            return const SizedBox.expand();
          },
        ),
      ),
    );
  }

  void openPanel() => showGeneralDialog<void>(
    context: root,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent,
    pageBuilder: (_, _, _) => const Text('panel'),
  );

  void openMenu(BuildContext context) => showMenu<void>(
    context: context,
    position: const RelativeRect.fromLTRB(10, 10, 10, 10),
    items: const [PopupMenuItem(child: Text('menu item'))],
  );

  void openDialog() => showDialog<void>(
    context: root,
    builder: (_) => const Dialog(child: Text('dialog')),
  );

  testWidgets('closes an anchored panel', (tester) async {
    await pumpApp(tester);
    openPanel();
    await tester.pumpAndSettle();
    expect(find.text('panel'), findsOneWidget);

    OpenPopover.close();
    await tester.pumpAndSettle();
    expect(find.text('panel'), findsNothing);
  });

  testWidgets('closes a context menu', (tester) async {
    await pumpApp(tester);
    openMenu(root);
    await tester.pumpAndSettle();
    expect(find.text('menu item'), findsOneWidget);

    OpenPopover.close();
    await tester.pumpAndSettle();
    expect(find.text('menu item'), findsNothing);
  });

  testWidgets('leaves a dialog open', (tester) async {
    await pumpApp(tester);
    openDialog();
    await tester.pumpAndSettle();

    OpenPopover.close();
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);
  });

  testWidgets('closes a menu over a dialog and keeps the dialog', (
    tester,
  ) async {
    await pumpApp(tester);
    openDialog();
    await tester.pumpAndSettle();
    openMenu(tester.element(find.text('dialog')));
    await tester.pumpAndSettle();

    OpenPopover.close();
    await tester.pumpAndSettle();
    expect(find.text('menu item'), findsNothing);
    expect(find.text('dialog'), findsOneWidget);
  });

  testWidgets('closes a right-click menu', (tester) async {
    await pumpApp(tester);
    final menu = ContextMenuOverlay();
    menu.show(root, const Text('right-click menu'), const Offset(40, 40));
    await tester.pump();
    expect(find.text('right-click menu'), findsOneWidget);

    OpenPopover.close();
    await tester.pump();
    expect(find.text('right-click menu'), findsNothing);
    expect(menu.isOpen, isFalse);
  });

  testWidgets('closes a right-click menu before the dialog under it', (
    tester,
  ) async {
    await pumpApp(tester);
    openDialog();
    await tester.pumpAndSettle();
    final menu = ContextMenuOverlay();
    menu.show(
      tester.element(find.text('dialog')),
      const Text('right-click menu'),
      const Offset(40, 40),
    );
    await tester.pump();

    OpenPopover.close();
    await tester.pumpAndSettle();
    expect(find.text('right-click menu'), findsNothing);
    expect(find.text('dialog'), findsOneWidget);
  });
}
