import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/server_member.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/services/activity_status.dart';
import 'package:rift/presentation/screens/home/members_sidebar/widgets/member_row.dart';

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

  Future<void> pump(WidgetTester tester, String? playing) => tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        BlocProvider<ServerMembersCubit>(create: (_) => StubMembersCubit()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: MemberRow(
                member: member,
                isOnline: true,
                playing: playing,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('says the game under the name', (tester) async {
    await pump(tester, 'Counter-Strike 2');
    expect(find.text('Playing Counter-Strike 2'), findsOneWidget);
    expect(find.text('Member One'), findsOneWidget);
  });

  testWidgets('says nothing with no game', (tester) async {
    await pump(tester, null);
    expect(find.textContaining('Playing'), findsNothing);
  });

  testWidgets('the longest name fits a narrow row on one line', (tester) async {
    await pump(tester, 'W' * ActivityStatus.maxLength);
    expect(tester.takeException(), isNull);
    final text = tester.widget<Text>(find.textContaining('Playing'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });
}
