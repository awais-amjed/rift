import 'dart:io';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/chat/search/message_search_field.dart';
import 'package:rift/presentation/common/search_dropdown_field.dart';
import 'package:rift/presentation/screens/home/members/widgets/members_search_field.dart';
import 'package:rift/presentation/screens/home/soundboard/widgets/soundboard_search_field.dart';
import 'package:rift/presentation/theme/app_text.dart';

import 'helpers/memory_storage.dart';

/// What you type into a search box is the size of what you type anywhere
/// else. Each box once drew its own bare `TextField` and chose its own size,
/// so the members, dropdown and message searches typed at 12 beside a
/// composer at 14, and on a phone the search page's field sat a step smaller
/// than the results under it.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  test('no search box in lib/ builds its own text field', () {
    final rawField = RegExp(r'^(?!\s*//).*[^\w]TextField\(', multiLine: true);
    final magnifier = RegExp(r'Icons\.search');
    final own = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (magnifier.hasMatch(source) && rawField.hasMatch(source)) {
        own.add(file.path);
      }
    }
    expect(own, isEmpty, reason: 'use SearchPill or SearchTextField');
  });

  Future<void> host(WidgetTester tester, Widget field) {
    return tester.pumpWidget(
      BlocProvider<ThemeCubit>(
        create: (_) => ThemeCubit(),
        child: MaterialApp(
          home: Material(
            child: Center(child: SizedBox(width: 320, child: field)),
          ),
        ),
      ),
    );
  }

  double typed(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText)).style.fontSize!;

  final fields = <String, Widget>{
    'message search': MessageSearchField(initial: '', onChanged: (_) {}),
    'members search': MembersSearchField(onChanged: (_) {}),
    'soundboard search': SoundboardSearchField(onChanged: (_) {}),
    'dropdown search': SearchDropdownField<String>(
      hintText: 'Find someone',
      onSearch: (_) async => const [],
      itemBuilder: (_, item, _) => Text(item),
    ),
  };

  for (final MapEntry(key: name, value: field) in fields.entries) {
    testWidgets('the $name types at the input size', (tester) async {
      await host(tester, field);
      expect(typed(tester), AppText.input.fontSize);
    });
  }
}
