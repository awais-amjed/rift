import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/member_page.dart';
import 'package:rift/data/classes/server_member.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/member_row.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/members_sidebar_list.dart';

import 'support/memory_storage.dart';
import 'support/rebuild_counter.dart';
import 'support/stub_members_cubit.dart';

/// How much of the member list somebody coming online redraws.
///
/// Presence changes all day on a busy server. The list used to rebuild every
/// row on screen for each one, and for every move between voice channels too,
/// which changes nothing it shows.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  final members = [
    for (var i = 0; i < 12; i++)
      ServerMember(
        id: 'm$i',
        username: 'm$i',
        displayName: 'Member ${i.toString().padLeft(2, '0')}',
        permissions: const UserPermissions(),
      ),
  ];
  final roster = ServerMembersState(
    people: MemberPage(members: members, hasMore: false),
    peopleCount: members.length,
    loaded: true,
  );
  const appState = AppState();

  Future<void> pump(
    WidgetTester tester,
    Set<String> online, {
    Map<String, String> playing = const {},
  }) {
    return tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<ServerMembersCubit>(create: (_) => StubMembersCubit()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 2000,
              child: MembersSidebarList(
                key: const ValueKey('list'),
                appState: appState,
                roster: roster,
                onlineIds: online,
                onlineKnown: true,
                playing: playing,
                myId: 'm0',
                onLoadMore: () {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('somebody coming online redraws their row only', (tester) async {
    await pump(tester, {'m0', 'm1'});
    expect(find.byType(MemberRow), findsNWidgets(12));

    final counts = await countRebuilds(() => pump(tester, {'m0', 'm1', 'm7'}));
    expect(counts[MemberRow], 1);
    // And it moved: Online now holds three.
    expect(find.text('ONLINE — 3'), findsOneWidget);
  });

  testWidgets('offline rows fade by colour, not in a layer each', (
    tester,
  ) async {
    await pump(tester, {'m0', 'm1'});
    // An Opacity round each offline row drew it into a layer of its own on
    // every frame the window drew.
    expect(
      find.descendant(
        of: find.byType(MemberRow),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
    double alphaOf(String name) =>
        tester.widget<Text>(find.text(name)).style!.color!.a;
    final online = alphaOf('Member 01');
    expect(alphaOf('Member 07'), closeTo(online * 0.4, 0.01));
  });

  testWidgets('nothing changing redraws no row', (tester) async {
    await pump(tester, {'m0', 'm1'});
    final counts = await countRebuilds(() => pump(tester, {'m0', 'm1'}));
    expect(counts[MemberRow], isNull);
  });

  testWidgets('somebody starting a game redraws their row only, and says it', (
    tester,
  ) async {
    await pump(tester, {'m0', 'm1'});
    final counts = await countRebuilds(
      () => pump(tester, {'m0', 'm1'}, playing: {'m1': 'Counter-Strike 2'}),
    );
    expect(counts[MemberRow], 1);
    expect(find.text('Playing Counter-Strike 2'), findsOneWidget);
  });

  testWidgets('the same games in a new map redraw no row', (tester) async {
    await pump(tester, {'m0', 'm1'}, playing: {'m1': 'Dota 2'});
    final counts = await countRebuilds(
      () => pump(tester, {'m0', 'm1'}, playing: {'m1': 'Dota 2'}),
    );
    expect(counts[MemberRow], isNull);
  });
}
