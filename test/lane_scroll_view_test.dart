import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/lane_scroll_view.dart';
import 'package:rift/presentation/common/scroll_lane.dart';

import 'helpers/memory_storage.dart';

/// The scrollbar's lane: content that scrolls stops short of it, so the
/// thumb never sits on a menu's rows or the soundboard's clip names (Dec 3);
/// content that fits keeps the whole width.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  const content = Key('content');

  Future<Rect> contentIn(WidgetTester tester, double height) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider(
          create: (_) => ThemeCubit(),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                height: 100,
                child: LaneScrollView(
                  child: SizedBox(key: content, height: height),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.getRect(find.byKey(content));
  }

  testWidgets('scrolling content leaves the lane clear', (tester) async {
    final rect = await contentIn(tester, 300);
    expect(rect.right, 200 - ScrollLane.gutter);
    expect(find.byType(RawScrollbar), findsOneWidget);
    expect(
      find.byType(Scrollbar),
      findsNothing,
      reason: 'the platform scrollbar over the content is off',
    );
  });

  testWidgets('content that fits keeps the whole width', (tester) async {
    final rect = await contentIn(tester, 60);
    expect(rect.right, 200);
  });
}
