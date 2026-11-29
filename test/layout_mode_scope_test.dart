import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/enums/layout_mode.dart';
import 'package:rift/presentation/responsive/shell_scope.dart';

/// A window dragged wider changes its size on every step, and on Windows each
/// step waits for its frame. A widget that asks for the layout mode must be
/// rebuilt when the mode changes, not on every step: read off the media query,
/// the channel list, each message and every row rebuilt for the whole drag.
void main() {
  testWidgets('a resize within one mode rebuilds nothing that asked for it', (
    tester,
  ) async {
    final modes = <LayoutMode>[];
    final reader = Builder(
      builder: (context) {
        modes.add(context.layoutMode);
        return const SizedBox();
      },
    );
    Widget at(double width) => MediaQuery(
      data: MediaQueryData(size: Size(width, 800)),
      child: LayoutModeScope(child: reader),
    );

    await tester.pumpWidget(at(1300));
    for (final width in <double>[1310, 1500, 2400, 5120, 1200]) {
      await tester.pumpWidget(at(width));
    }
    expect(modes, [LayoutMode.expanded]);

    await tester.pumpWidget(at(900));
    expect(modes, [LayoutMode.expanded, LayoutMode.medium]);
  });

  testWidgets('without a scope the mode still comes from the window', (
    tester,
  ) async {
    late LayoutMode mode;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Builder(
          builder: (context) {
            mode = context.layoutMode;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(mode, LayoutMode.compact);
  });
}
