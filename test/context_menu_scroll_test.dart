import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/context_menu/context_menu_item.dart';
import 'package:rift/presentation/common/context_menu/context_menu_layout.dart';
import 'package:rift/presentation/common/context_menu/context_menu_panel.dart';

/// In-memory stand-in so the HydratedCubit can be built in tests.
class _MemoryStorage implements Storage {
  final Map<String, dynamic> _data = {};

  @override
  dynamic read(String key) => _data[key];

  @override
  Future<void> write(String key, dynamic value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);

  @override
  Future<void> clear() async => _data.clear();

  @override
  Future<void> close() async {}
}

/// A menu taller than the window scrolls rather than losing its last rows: a
/// member's menu in a window 657 px tall hid Kick and Ban below the bottom
/// edge, with no way to reach them.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  testWidgets('a menu taller than the window scrolls to its last row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var lastTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<ThemeCubit>(
            create: (_) => ThemeCubit(),
            child: CustomSingleChildLayout(
              delegate: ContextMenuLayout.atPoint(const Offset(100, 100)),
              child: ContextMenuPanel(
                heading: 'Member',
                subheading: 'Winnie',
                children: [
                  for (var i = 0; i < 20; i++)
                    ContextMenuItem(label: 'Row $i', onTap: () {}),
                  ContextMenuItem(
                    label: 'Kick from server',
                    onTap: () => lastTapped = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final panel = tester.getRect(find.byType(ContextMenuPanel));
    expect(panel.bottom, lessThanOrEqualTo(300));
    expect(find.text('MEMBER'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Kick from server'),
      100,
      scrollable: find.byType(Scrollable),
    );
    await tester.tap(find.text('Kick from server'));
    expect(lastTapped, isTrue);
    // The heading stays put while the rows scroll under it.
    expect(tester.getRect(find.text('MEMBER')).top, greaterThan(panel.top));
  });
}
