import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/servers/manage/widgets/manage_nav.dart';

import 'helpers/memory_storage.dart';

/// Manage server's pages beside the page, in a window too short for all of
/// them: the column scrolls rather than running past the dialog's foot,
/// where Flutter drew its overflow stripes over the last rows (Dec 3).
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  testWidgets('a short column scrolls instead of overflowing', (tester) async {
    final tabs = List.generate(14, (i) => 'Page $i');
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider(
          create: (_) => ThemeCubit(),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                height: 260,
                child: ManageNav<String>(
                  tabs: tabs,
                  active: tabs.first,
                  onSelected: (_) {},
                  labelOf: (tab) => tab,
                  iconOf: (_) => Icons.tune_rounded,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull, reason: 'no overflow');
    expect(
      find.text('Page 13').hitTestable(),
      findsNothing,
      reason: 'below the fold',
    );

    await tester.scrollUntilVisible(
      find.text('Page 13'),
      100,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('Page 13').hitTestable(), findsOneWidget);
  });
}
