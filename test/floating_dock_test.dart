import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/presentation/screens/home/sidebar/widgets/floating_dock.dart';

/// The sidebar's dock floats over the list rather than taking a strip of
/// its own, which cut the last row off above it; the list is padded by the
/// dock's height instead, so its last row can still scroll clear.
void main() {
  Future<void> pump(WidgetTester tester, double dockHeight) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 200,
              height: 400,
              child: FloatingDock(
                body: Builder(
                  builder: (context) => Text(
                    'inset ${FloatingDock.insetOf(context)}',
                    key: const Key('body'),
                  ),
                ),
                dock: SizedBox(key: const Key('dock'), height: dockHeight),
              ),
            ),
          ),
        ),
      );

  testWidgets('the list runs the full height, under the dock', (tester) async {
    await pump(tester, 120);
    await tester.pump();
    final stack = tester.getRect(find.byType(FloatingDock));
    expect(tester.getRect(find.byKey(const Key('dock'))).bottom, stack.bottom);
    expect(
      tester
          .getSize(
            find
                .ancestor(
                  of: find.byKey(const Key('body')),
                  matching: find.byType(Positioned),
                )
                .first,
          )
          .height,
      400,
    );
  });

  testWidgets('the list is told the dock\'s height, and follows it', (
    tester,
  ) async {
    await pump(tester, 120);
    await tester.pump();
    expect(find.text('inset 120.0'), findsOneWidget);
    await pump(tester, 180);
    await tester.pump();
    expect(find.text('inset 180.0'), findsOneWidget);
  });

  testWidgets('nothing beneath a dock to pad for outside one', (tester) async {
    await tester.pumpWidget(
      Builder(
        builder: (context) => Text(
          'inset ${FloatingDock.insetOf(context)}',
          textDirection: TextDirection.ltr,
        ),
      ),
    );
    expect(find.text('inset 0.0'), findsOneWidget);
  });
}
