import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/app_button.dart';
import 'package:rift/presentation/screens/home/dms/widgets/account/central_account_banner.dart';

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

/// Your own Rift account, at the top of the Friends page: the handle people
/// type to add you, easy to copy or pass on, and the few facts central keeps.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  late List<String> copied;

  Future<void> pump(
    WidgetTester tester, {
    double width = 800,
    double textScale = 1,
    DateTime? since,
    int? remaining,
    int? quota,
    VoidCallback? onChangeHandle,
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
                  child: CentralAccountBanner(
                    handle: 'nova_7',
                    accountId: 'a1b2',
                    since: since,
                    remaining: remaining,
                    quota: quota,
                    onChangeHandle: onChangeHandle ?? () {},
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
      find.text('Only people who type your handle exactly can add you'),
      findsOneWidget,
    );
  });

  testWidgets('Copy puts the bare handle on the clipboard', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Copy handle'));
    await tester.pump();
    expect(copied, ['nova_7']);
    expect(find.text('Copied'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Copy handle'), findsOneWidget);
  });

  testWidgets('has no Share my handle: Copy is the way to pass it on', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Share my handle'), findsNothing);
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
    expect(find.textContaining('messages left today'), findsNothing);

    await pump(tester, remaining: 186, quota: 200);
    expect(find.text('186 of 200 messages left today'), findsOneWidget);
  });

  testWidgets('wide, Copy handle is the blue button on the right, beside '
      'Change handle', (tester) async {
    await pump(tester, width: 760);
    final handle = tester.getCenter(find.text('@nova_7'));
    final copy = tester.getCenter(find.text('Copy handle'));
    final change = tester.getCenter(find.text('Change handle'));
    // On the handle's line, at the right, just before Change handle.
    expect(copy.dy, closeTo(handle.dy, 4));
    expect(copy.dx, greaterThan(handle.dx));
    expect(copy.dx, lessThan(change.dx));
    final button = tester.widget<AppButton>(
      find.ancestor(
        of: find.text('Copy handle'),
        matching: find.byType(AppButton),
      ),
    );
    expect(button.variant, AppButtonVariant.primary);
  });

  testWidgets('narrow, Change handle goes under the handle', (tester) async {
    await pump(tester, width: 320, since: DateTime(2026, 10, 3));
    expect(tester.takeException(), isNull);
    final handle = tester.getBottomLeft(find.text('@nova_7'));
    final change = tester.getTopLeft(find.text('Change handle'));
    expect(change.dy, greaterThan(handle.dy));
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
