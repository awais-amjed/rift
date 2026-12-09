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
import 'package:rift/presentation/common/controller_glyph.dart';
import 'package:rift/presentation/common/label_pill.dart';
import 'package:rift/presentation/common/user_avatar.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/member_row.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/role_chip.dart';
import 'package:rift/presentation/theme/app_text.dart';
import 'package:rift/presentation/theme/custom_colors.dart';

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

  testWidgets('a controller on the avatar, the game under the name in green', (
    tester,
  ) async {
    await pump(tester, 'Counter-Strike 2');
    expect(find.text('Counter-Strike 2'), findsOneWidget);
    expect(find.textContaining('Playing'), findsNothing);
    expect(find.text('Member One'), findsOneWidget);
    // The controller takes the presence dot's corner of the avatar.
    final icon = tester.getRect(find.byType(ControllerGlyph));
    final avatar = tester.getRect(find.byType(UserAvatar));
    expect(avatar.inflate(4).contains(icon.center), isTrue);
    expect(icon.center.dx, greaterThan(avatar.center.dx));
    expect(icon.center.dy, greaterThan(avatar.center.dy));
    // The game, under the name, in the online green.
    final game = tester.getRect(find.text('Counter-Strike 2'));
    expect(
      game.top,
      greaterThan(tester.getRect(find.text('Member One')).bottom),
    );
    final color = tester
        .widget<Text>(find.text('Counter-Strike 2'))
        .style
        ?.color;
    expect(color, anyOf(CustomColors.success, CustomColors.successInkLight));
  });

  testWidgets('says nothing with no game', (tester) async {
    await pump(tester, null);
    expect(find.byType(ControllerGlyph), findsNothing);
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

  testWidgets('its role pill is the small one, and only here', (tester) async {
    await pump(
      tester,
      null,
      role: const Role(id: 'r', name: 'Owner', position: 1, permissions: 0),
    );
    final text = tester.widget<Text>(find.text('OWNER'));
    expect(text.style?.fontSize, AppText.roleChipSmall.fontSize);
    // The same pill anywhere else, a profile's or a card's, keeps 11.
    expect(const LabelPill(label: 'Owner').small, isFalse);
    expect(AppText.roleChip.fontSize, 11);
  });
}
