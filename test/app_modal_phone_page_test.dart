import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/app_modal.dart';
import 'package:rift/presentation/common/back_chevron_button.dart';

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

/// A phone's page set its title large on a line of its own under the arrow,
/// which pushed what the page is for down the screen; a chat's and settings'
/// put it beside the arrow. Every page does now (Dec 12 2026, the owner on a
/// phone), and a subtitle — often a sentence — stays whole under the bar.
void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  const subtitle =
      'Find a server, join one you were invited to, make your own, or find '
      'a bot';

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      BlocProvider(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AppModal(
                  title: 'Add a server',
                  subtitle: subtitle,
                  pageOnPhone: true,
                  content: SizedBox(height: 40, width: 200),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('the title rides beside the arrow', (tester) async {
    await open(tester);

    final back = tester.getRect(find.byType(BackChevronButton));
    final title = tester.getRect(find.text('Add a server'));
    expect((title.center.dy - back.center.dy).abs(), lessThan(2));
    expect(title.left, greaterThan(back.right));
  });

  testWidgets('a subtitle stays whole, under the bar', (tester) async {
    await open(tester);

    final back = tester.getRect(find.byType(BackChevronButton));
    final line = find.text(subtitle);
    expect(tester.getRect(line).top, greaterThanOrEqualTo(back.bottom));
    final painter = tester.renderObject<RenderParagraph>(line);
    expect(painter.didExceedMaxLines, isFalse);
  });
}
