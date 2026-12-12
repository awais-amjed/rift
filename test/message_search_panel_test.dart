import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/search_hit.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/message_search/message_search_cubit.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/services/search/search_query.dart';
import 'package:rift/presentation/common/back_chevron_button.dart';
import 'package:rift/presentation/common/chat/search/message_search_field.dart';
import 'package:rift/presentation/common/chat/search/message_search_panel.dart';
import 'package:rift/presentation/common/chat/search/search_snippet.dart';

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

final _slot = MessageCacheSlot.channel(
  supabaseUrl: 'https://s.test',
  serverId: 'S',
  channelId: 'a',
);

void main() {
  setUpAll(() => HydratedBloc.storage = _MemoryStorage());

  Future<void> host(WidgetTester tester, Widget child) => tester.pumpWidget(
    BlocProvider<ThemeCubit>(
      create: (_) => ThemeCubit(),
      child: MaterialApp(
        home: Scaffold(
          body: Center(child: SizedBox(width: 480, child: child)),
        ),
      ),
    ),
  );

  testWidgets('a snippet marks each match and only the matches', (
    tester,
  ) async {
    await host(
      tester,
      const SearchSnippet(
        snippet:
            'the ${SearchHit.markStart}stream${SearchHit.markEnd} and the '
            '${SearchHit.markStart}stream${SearchHit.markEnd} again',
      ),
    );
    final text = tester.widget<RichText>(find.byType(RichText).first);
    final marked = <String>[];
    final plain = StringBuffer();
    text.text.visitChildren((span) {
      if (span is TextSpan && span.text != null) {
        if (span.style?.backgroundColor != null) {
          marked.add(span.text!);
        } else {
          plain.write(span.text);
        }
      }
      return true;
    });
    expect(marked, ['stream', 'stream']);
    expect(plain.toString(), 'the  and the  again');
    expect(text.text.toPlainText(), isNot(contains(SearchHit.markStart)));
  });

  testWidgets('nothing found on a server too old to search says so', (
    tester,
  ) async {
    final cubit = MessageSearchCubit(
      search: (_, _, {limit = 50, beforeRowId}) async => const [],
    )..openIn(SearchScope.conversation(_slot));
    addTearDown(cubit.close);
    await host(
      tester,
      BlocProvider.value(
        value: cubit,
        child: MessageSearchPanel(
          choices: [
            (label: '#a', scope: SearchScope.conversation(_slot)),
            (label: 'Everywhere', scope: const SearchScope.everything()),
          ],
          whereOf: (_) => null,
          onOpen: (_) {},
          needsUpdate: true,
        ),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'stream');
    await tester.pump(MessageSearchCubit.debounce);
    await tester.pump();
    expect(find.text('This server needs an update for search.'), findsOne);

    // Everywhere looks past that server, so it is not the reason there.
    await tester.tap(find.text('Everywhere'));
    await tester.pump();
    await tester.pump();
    expect(find.text('This server needs an update for search.'), findsNothing);
    expect(find.text('Nothing found'), findsOne);
    // How many messages are kept moved to a tab of its own.
    expect(find.textContaining('Settings › Search can keep more'), findsOne);
  });

  testWidgets('a search begun over a whole server names each channel', (
    tester,
  ) async {
    // From the quick switcher: no conversation to start in, so the first
    // scope is already wide and every result needs its place.
    const server = SearchScope.scopes(['server:https://s.test:S']);
    final cubit = MessageSearchCubit(
      search: (_, _, {limit = 50, beforeRowId}) async => [
        SearchHit(
          slot: _slot,
          messageId: 1,
          senderId: 'u',
          senderName: 'Cara',
          createdAt: DateTime.utc(2026, 12, 7),
          snippet: '${SearchHit.markStart}kiwi${SearchHit.markEnd}',
          onlyHere: false,
          unencrypted: false,
          rowId: 1,
        ),
      ],
    )..openIn(server);
    addTearDown(cubit.close);
    final members = ServerMembersCubit(
      session: SessionRepository(),
      serverId: 'S',
    );
    addTearDown(members.close);
    await host(
      tester,
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider.value(value: members),
        ],
        child: MessageSearchPanel(
          choices: const [
            (label: 'This server', scope: server),
            (label: 'Everywhere', scope: SearchScope.everything()),
          ],
          whereOf: (_) => '#random',
          onOpen: (_) {},
        ),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'kiwi');
    await tester.pump(MessageSearchCubit.debounce);
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('#random'), findsOneWidget);
  });

  testWidgets('a result names a mentioned member as the chat does', (
    tester,
  ) async {
    final cubit = MessageSearchCubit(
      search: (_, _, {limit = 50, beforeRowId}) async => [
        SearchHit(
          slot: _slot,
          messageId: 1,
          senderId: 'u',
          senderName: 'Cara',
          createdAt: DateTime.utc(2026, 12, 7),
          snippet: '@macfinal ${SearchHit.markStart}icon${SearchHit.markEnd}',
          onlyHere: false,
          unencrypted: false,
          rowId: 1,
        ),
      ],
      names: (_, _) async => {'macfinal': 'Mac Final'},
    )..openIn(SearchScope.conversation(_slot));
    addTearDown(cubit.close);
    final members = ServerMembersCubit(
      session: SessionRepository(),
      serverId: 'S',
    );
    addTearDown(members.close);
    await host(
      tester,
      MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider.value(value: members),
        ],
        child: MessageSearchPanel(
          choices: [(label: '#a', scope: SearchScope.conversation(_slot))],
          whereOf: (_) => null,
          onOpen: (_) {},
          needsUpdate: false,
        ),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'icon');
    await tester.pump(MessageSearchCubit.debounce);
    await tester.pump();
    await tester.pump();
    final snippet = tester.widget<RichText>(
      find.descendant(
        of: find.byType(SearchSnippet),
        matching: find.byType(RichText),
      ),
    );
    expect(snippet.text.toPlainText(), '@Mac Final icon');
  });

  testWidgets('on a phone the field and the count keep off the edges', (
    tester,
  ) async {
    // The page gives its body no padding, and the field ran edge to edge
    // with "3 results" cut off at the right (Dec 12, on a phone).
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SearchHit hit(int id) => SearchHit(
      slot: _slot,
      messageId: id,
      senderId: 'u',
      senderName: 'Cara',
      createdAt: DateTime.utc(2026, 12, 7),
      snippet: '${SearchHit.markStart}icon${SearchHit.markEnd} test',
      onlyHere: false,
      unencrypted: false,
      rowId: id,
    );
    final cubit = MessageSearchCubit(
      search: (_, _, {limit = 50, beforeRowId}) async => [
        for (var id = 1; id <= 3; id++) hit(id),
      ],
    )..openIn(SearchScope.conversation(_slot));
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<ServerMembersCubit>(
            create: (_) =>
                ServerMembersCubit(session: SessionRepository(), serverId: 'S'),
          ),
          BlocProvider.value(value: cubit),
        ],
        child: MaterialApp(
          home: MessageSearchPanel(
            choices: [
              (label: '#random', scope: SearchScope.conversation(_slot)),
              (label: 'This server', scope: const SearchScope.everything()),
              (label: 'Everywhere', scope: const SearchScope.everything()),
            ],
            whereOf: (_) => null,
            onOpen: (_) {},
            asPage: true,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(EditableText), 'icon');
    await tester.pump(MessageSearchCubit.debounce);
    await tester.pump();

    final field = tester.getRect(find.byType(MessageSearchField));
    expect(field.left, greaterThanOrEqualTo(12));
    expect(field.right, lessThanOrEqualTo(390 - 12));
    final count = tester.getRect(find.text('3 results'));
    expect(count.right, lessThanOrEqualTo(390 - 12));

    // The title rides beside the back arrow, as a chat's and settings' do,
    // rather than set large on a line of its own with the field hard under
    // it (Dec 12, the owner on a phone).
    final back = tester.getRect(find.byType(BackChevronButton));
    final title = tester.getRect(find.text('Search'));
    expect((title.center.dy - back.center.dy).abs(), lessThan(2));
    expect(title.left, greaterThan(back.right));
    expect(field.top - back.bottom, greaterThanOrEqualTo(12));
  });

  testWidgets('clearing the field keeps the caret in it', (tester) async {
    String? last;
    await host(
      tester,
      MessageSearchField(initial: 'kiwi', onChanged: (v) => last = v),
    );
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(last, '');
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
  });
}
