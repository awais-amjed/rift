import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/enums/layout_mode.dart';
import 'package:rift/logic/cubits/central_dm/central_dm_cubit.dart';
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

class _Central extends Cubit<CentralDmState> implements CentralDmCubit {
  _Central(String? handle)
    : super(
        CentralDmState(
          status: handle == null
              ? CentralDmStatus.signedOut
              : CentralDmStatus.ready,
          myHandle: handle,
          myId: 'me',
        ),
      );

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
    String? handle = 'nova_7',
  }) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<CentralDmCubit>.value(value: _Central(handle)),
        ],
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

  testWidgets('Home has your Rift account a tap away', (tester) async {
    // A phone's window: the sheet closes itself anywhere wider.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, onHome: true, onServer: false);
    await tester.tap(find.byTooltip('Your Rift account'));
    await tester.pumpAndSettle();
    expect(find.text('@nova_7'), findsOneWidget);
    expect(find.text('Share my handle'), findsOneWidget);
  });

  testWidgets('signed out, Home has no account button', (tester) async {
    await pump(tester, onHome: true, onServer: false, handle: null);
    expect(find.byTooltip('Your Rift account'), findsNothing);
  });

  testWidgets('a server has no account button', (tester) async {
    await pump(tester, onHome: false, onServer: true);
    expect(find.byTooltip('Your Rift account'), findsNothing);
  });
}
