import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/dms/widgets/account/central_account_card.dart';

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

/// Your own Rift account, opened from the foot of the Rift DMs column or a
/// phone's account button: the handle people type to add you, easy to pass
/// on or change, and the few facts central keeps.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  late List<String> copied;

  Future<void> pump(
    WidgetTester tester, {
    double width = 360,
    double textScale = 1,
    DateTime? since,
    int? remaining,
    int? quota,
    VoidCallback? onChangeHandle,
    VoidCallback? onOpenSettings,
  }) async {
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await tester.pumpWidget(
      BlocProvider<ThemeCubit>(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: CentralAccountCard(
                    handle: 'nova_7',
                    accountId: 'a1b2',
                    since: since,
                    remaining: remaining,
                    quota: quota,
                    onChangeHandle: onChangeHandle ?? () {},
                    onOpenSettings: onOpenSettings,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows the handle people type to add you', (tester) async {
    await pump(tester);
    expect(find.text('@nova_7'), findsOneWidget);
    expect(
      find.text('Only people who type your handle exactly can add you.'),
      findsOneWidget,
    );
  });

  testWidgets('Copy handle puts the bare handle on the clipboard', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Share my handle'), findsNothing);
    await tester.tap(find.text('Copy handle'));
    await tester.pump();
    expect(copied, ['nova_7']);
    expect(find.text('Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Copy handle'), findsOneWidget);
  });

  testWidgets('Change handle asks for it', (tester) async {
    var asked = 0;
    await pump(tester, onChangeHandle: () => asked++);
    await tester.tap(find.text('Change handle'));
    expect(asked, 1);
  });

  testWidgets('says how long the account has been there, once known', (
    tester,
  ) async {
    await pump(tester);
    expect(find.textContaining('Rift account since'), findsNothing);

    await pump(tester, since: DateTime(2026, 10, 3));
    expect(find.text('Rift account since Oct 2026'), findsOneWidget);
  });

  testWidgets('shows the day\'s messages left, once known', (tester) async {
    await pump(tester);
    expect(find.text('Messages left today'), findsNothing);

    await pump(tester, remaining: 186, quota: 200);
    expect(find.text('Messages left today'), findsOneWidget);
    expect(find.text('186 of 200'), findsOneWidget);
  });

  testWidgets('the settings link is there only when it leads somewhere', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Account & backup settings'), findsNothing);

    var opened = 0;
    await pump(tester, onOpenSettings: () => opened++);
    await tester.tap(find.text('Account & backup settings'));
    expect(opened, 1);
  });

  testWidgets('fits a phone at twice the text size', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(
      tester,
      width: 360,
      textScale: 2,
      since: DateTime(2026, 10, 3),
      remaining: 186,
      quota: 200,
    );
    expect(tester.takeException(), isNull);
  });
}
