import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/enums/layout_mode.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/mobile/widgets/switcher_actions.dart';

import 'shell_scope_harness.dart';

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

/// The members of a server were a chat away on a phone: the list's own bar had
/// only the magnifier, and the button lived in each channel's header.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  Future<void> pump(
    WidgetTester tester, {
    required bool onHome,
    required bool onServer,
    VoidCallback? onMembers,
  }) async {
    await tester.pumpWidget(
      BlocProvider<ThemeCubit>(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: Scaffold(
            body: withShellScope(
              mode: LayoutMode.compact,
              onToggleMembers: onMembers,
              Center(
                child: SwitcherActions(onHome: onHome, onServer: onServer),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('on a server the members are a tap from the list', (
    tester,
  ) async {
    var opened = 0;
    await pump(
      tester,
      onHome: false,
      onServer: true,
      onMembers: () => opened++,
    );

    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.people_alt_rounded));
    expect(opened, 1);
  });

  testWidgets('Home has nobody to list', (tester) async {
    await pump(tester, onHome: true, onServer: false);

    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    expect(find.byIcon(Icons.people_alt_rounded), findsNothing);
  });

  testWidgets('with no server and Home not picked there is nothing', (
    tester,
  ) async {
    await pump(tester, onHome: false, onServer: false);

    expect(find.byIcon(Icons.search_rounded), findsNothing);
    expect(find.byIcon(Icons.people_alt_rounded), findsNothing);
  });
}
