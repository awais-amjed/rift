import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/role.dart';
import 'package:rift/data/classes/server_member.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/services/activity_status.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/member_row.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/role_chip.dart';

import 'support/memory_storage.dart';
import 'support/stub_members_cubit.dart';

/// A member's row says what they are playing (#25), on one line.
void main() {
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  const member = ServerMember(
    id: 'm1',
    username: 'm1',
    displayName: 'Member One',
    permissions: UserPermissions(),
  );

  Future<void> pump(
    WidgetTester tester,
    String? playing, {
    Role? role,
    double width = 240,
  }) => tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        BlocProvider<ServerMembersCubit>(create: (_) => StubMembersCubit()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: MemberRow(
                member: member,
                isOnline: true,
                playing: playing,
                role: role,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('says the game under the name, by a controller', (tester) async {
    await pump(tester, 'Counter-Strike 2');
    expect(find.text('Counter-Strike 2'), findsOneWidget);
    expect(find.textContaining('Playing'), findsNothing);
    expect(find.byIcon(Icons.sports_esports_outlined), findsOneWidget);
    expect(find.text('Member One'), findsOneWidget);
    // The controller sits on the game's line, under the name.
    final icon = tester.getRect(find.byIcon(Icons.sports_esports_outlined));
    final game = tester.getRect(find.text('Counter-Strike 2'));
    final name = tester.getRect(find.text('Member One'));
    expect(icon.center.dy, closeTo(game.center.dy, 1));
    expect(game.top, greaterThan(name.bottom));
  });

  testWidgets('says nothing with no game', (tester) async {
    await pump(tester, null);
    expect(find.byIcon(Icons.sports_esports_outlined), findsNothing);
  });

  testWidgets('the longest name fits a narrow row on one line', (tester) async {
    await pump(tester, 'W' * ActivityStatus.maxLength);
    expect(tester.takeException(), isNull);
    final text = tester.widget<Text>(find.text('W' * ActivityStatus.maxLength));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets("the game has the row's width, not what the chip leaves", (
    tester,
  ) async {
    // The sidebar's row, with a role chip beside the name: the chip used to
    // squeeze the game too, and "Counter-Strike 2" came out "Counte…".
    await pump(
      tester,
      'Counter-Strike 2',
      role: const Role(id: 'r', name: 'Owner', position: 1, permissions: 0),
      width: 220,
    );
    // The test font draws each letter a square, so measure the room it is
    // given: it runs on under the chip.
    final line = tester.getRect(find.text('Counter-Strike 2'));
    final chip = tester.getRect(find.byType(RoleChip));
    expect(line.right, greaterThan(chip.left));
  });
}
