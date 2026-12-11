import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/common/emoji_text.dart';
import 'package:rift/presentation/theme/theme_context.dart';

void main() {
  testWidgets('a picked mention is drawn in the field as the chat draws it', (
    tester,
  ) async {
    final controller = EmojiTextEditingController(
      picked: const {'Benny': 'benny'},
    )..text = '@Benny hello @Nobody';
    addTearDown(controller.dispose);
    late TextSpan span;
    late Color accent;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [ThemeState()]),
        home: Builder(
          builder: (context) {
            accent = context.theme.accentBright;
            span = controller.buildTextSpan(
              context: context,
              style: const TextStyle(),
              withComposing: false,
            );
            return const SizedBox();
          },
        ),
      ),
    );

    final colours = <String, Color?>{};
    span.visitChildren((child) {
      if (child is TextSpan && child.text != null && child.text!.isNotEmpty) {
        colours[child.text!] = child.style?.color;
      }
      return true;
    });
    expect(span.toPlainText(), '@Benny hello @Nobody');
    expect(colours['@Benny'], accent);
    expect(colours.entries.where((e) => e.value == accent).map((e) => e.key), [
      '@Benny',
    ], reason: 'a name nobody picked is not lit up');
  });
}
