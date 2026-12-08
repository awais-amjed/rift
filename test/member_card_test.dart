import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rift/data/classes/participant_info.dart';
import 'package:rift/data/classes/role.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/classes/server_member.dart';
import 'package:rift/data/classes/server_user.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/app/app_cubit.dart';
import 'package:rift/logic/cubits/channel_presence/channel_presence_cubit.dart';
import 'package:rift/logic/cubits/dm/dm_cubit.dart';
import 'package:rift/logic/cubits/livekit/livekit_cubit.dart';
import 'package:rift/logic/cubits/server/server_cubit.dart';
import 'package:rift/logic/cubits/server_members/server_members_cubit.dart';
import 'package:rift/logic/cubits/share_about/share_about_cubit.dart';
import 'package:rift/logic/cubits/theme/theme_cubit.dart';
import 'package:rift/logic/cubits/voice_listeners/voice_listeners_cubit.dart';
import 'package:rift/presentation/common/server_scope.dart';
import 'package:rift/presentation/screens/home/channels/channel_list/widgets/voice_channel_tile/widgets/member_card/member_card.dart';
import 'package:rift/presentation/screens/home/channels/channel_list/widgets/voice_channel_tile/widgets/member_card/member_card_anchor.dart';
import 'package:rift/presentation/screens/home/channels/channel_list/widgets/voice_channel_tile/widgets/member_card/member_card_layout.dart';
import 'package:rift_crypto/rift_crypto.dart';
import 'package:toastification/toastification.dart';

import 'support/memory_storage.dart';
import 'support/stub_members_cubit.dart';

class _StubServerCubit extends Cubit<ServerState> implements ServerCubit {
  _StubServerCubit({bool moderator = false})
    : super(
        moderator
            ? ServerState(
                selectedServerId: 's1',
                servers: [
                  Server(
                    id: 's1',
                    name: 'Server1',
                    supabaseUrl: 'http://localhost',
                    token: 't',
                    user: ServerUser(
                      id: 'me',
                      username: 'me',
                      displayName: 'Me',
                      permissions: UserPermissions(isChannelManager: true),
                    ),
                  ),
                ],
              )
            : const ServerState(),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// No bot hears any channel.
class _StubVoiceListenersCubit extends Cubit<VoiceBotsState>
    implements VoiceListenersCubit {
  _StubVoiceListenersCubit() : super(const VoiceBotsState());

  @override
  bool hears(String channelId, String botId) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A DM cubit that records what it was asked to send.
class _StubDmCubit extends Cubit<DmState> implements DmCubit {
  _StubDmCubit() : super(const DmState());

  final sent = <String>[];

  @override
  Future<String?> sendQuickDm({
    required String peerId,
    required String peerName,
    required String text,
  }) async {
    sent.add('$peerId: $text');
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A call cubit holding whatever state the test gives it, and nothing else.
class _StubLiveKitCubit extends Cubit<LiveKitState> implements LiveKitCubit {
  _StubLiveKitCubit(super.initial);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Presence holding whatever the test says about who is where.
class _StubPresenceCubit extends Cubit<ChannelPresenceState>
    implements ChannelPresenceCubit {
  _StubPresenceCubit(super.initial);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _StubDmCubit dms;
  setUp(() => dms = _StubDmCubit());
  setUpAll(() => HydratedBloc.storage = MemoryStorage());

  /// A card on Alice's row. [sharing] and [channelId] are what a voice
  /// channel's row knows; leave both null for a members-sidebar row, which
  /// has the card look them up in [presence] and the call.
  Future<List<String>> pump(
    WidgetTester tester, {
    required bool? sharing,
    String? channelId = 'vc-1',
    ChannelPresenceState presence = const ChannelPresenceState(),
    bool inkWell = false,
    LiveKitState call = const LiveKitState(),
    ServerMembersState? members,
    AppCubit? app,
    bool moderator = false,
    Widget Function(Widget Function() row)? place,
  }) async {
    final watched = <String>[];
    Widget row() => SizedBox(
      width: 240,
      child: MemberCardAnchor(
        sharing: sharing,
        userId: 'alice',
        name: 'Alice',
        channelId: channelId,
        onWatch: (channel) => watched.add('alice in $channel'),
        builder: inkWell
            ? (open) => InkWell(
                mouseCursor: WidgetStateMouseCursor.clickable,
                onTap: open,
                child: const SizedBox(height: 32, child: Text('Alice')),
              )
            : null,
        child: inkWell
            ? null
            : const SizedBox(height: 32, child: Text('Alice')),
      ),
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
          BlocProvider<AppCubit>(create: (_) => app ?? AppCubit()),
          BlocProvider<DmCubit>.value(value: dms),
          BlocProvider<VoiceListenersCubit>(
            create: (_) => _StubVoiceListenersCubit(),
          ),
          BlocProvider<ServerCubit>(
            create: (_) => _StubServerCubit(moderator: moderator),
          ),
          BlocProvider<ServerMembersCubit>(
            create: (_) => StubMembersCubit(members),
          ),
          BlocProvider<LiveKitCubit>(create: (_) => _StubLiveKitCubit(call)),
          BlocProvider<ShareAboutCubit>(
            create: (_) => ShareAboutCubit(
              crypto: CryptoRepository(),
              keyFor: (_, _) async => null,
            ),
          ),
          BlocProvider<ChannelPresenceCubit>(
            create: (_) => _StubPresenceCubit(presence),
          ),
        ],
        child: ToastificationWrapper(
          child: MaterialApp(
            home: Scaffold(
              // The card is about the server its roster is on, and opens in
              // the overlay with that scope carried along.
              body: ServerScope(
                server: SessionRepository().on('s1'),
                child:
                    place?.call(row) ??
                    Column(
                      children: [
                        row(),
                        const SizedBox(height: 400, child: Text('elsewhere')),
                      ],
                    ),
              ),
            ),
          ),
        ),
      ),
    );
    return watched;
  }

  testWidgets('a click on somebody sharing opens the card, and its button '
      'watches', (tester) async {
    final watched = await pump(tester, sharing: true);
    expect(find.text('Join and watch'), findsNothing);

    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Sharing their screen'), findsOneWidget);
    expect(find.text('Join and watch'), findsOneWidget);

    await tester.tap(find.text('Join and watch'));
    await tester.pumpAndSettle();
    expect(watched, ['alice in vc-1']);
    expect(find.text('Join and watch'), findsNothing);
  });

  testWidgets('a click anywhere else closes it', (tester) async {
    await pump(tester, sharing: true);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Sharing their screen'), findsOneWidget);

    await tester.tap(find.text('elsewhere'));
    await tester.pumpAndSettle();
    expect(find.text('Sharing their screen'), findsNothing);
  });

  testWidgets('a click on the row again closes it', (tester) async {
    await pump(tester, sharing: true);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alice').first);
    await tester.pumpAndSettle();
    expect(find.text('Sharing their screen'), findsNothing);
  });

  // Report f0af183e (Dec 2): with a card open, somebody stuck joining a call
  // moved the row's item in the channel list, and the card measured its row
  // in the middle of that build, before the list had placed the item again.
  // The throw drew Flutter's grey error box in the overlay, over the whole
  // window, until a restart.
  testWidgets('a list rebuilt under an open card leaves it standing', (
    tester,
  ) async {
    final above = ValueNotifier(false);
    await pump(
      tester,
      sharing: true,
      place: (row) => ValueListenableBuilder<bool>(
        valueListenable: above,
        builder: (context, showAbove, _) => ListView(
          children: [
            // Room above, so the card is not held against the window's top.
            const SizedBox(key: ValueKey('top'), height: 200),
            // A row turning up above theirs moves it down the list, and a
            // moved item has no place in it until the list lays out again.
            if (showAbove)
              const SizedBox(
                key: ValueKey('above'),
                height: 32,
                child: Text('a channel'),
              ),
            KeyedSubtree(key: const ValueKey('alice'), child: row()),
            const SizedBox(
              key: ValueKey('rest'),
              height: 400,
              child: Text('elsewhere'),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Sharing their screen'), findsOneWidget);
    final before = tester.getTopLeft(find.byType(MemberCard));

    above.value = true;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.text('Sharing their screen'), findsOneWidget);
    // And it moved down with the row.
    expect(
      tester.getTopLeft(find.byType(MemberCard)),
      before + const Offset(0, 32),
    );
  });

  testWidgets('somebody not sharing opens the card, without Watch', (
    tester,
  ) async {
    await pump(tester, sharing: false);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mute for you'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Message Alice'), findsOneWidget);
    expect(find.text('Sharing their screen'), findsNothing);
    expect(find.text('Join and watch'), findsNothing);
  });

  testWidgets('from inside their call the button only watches', (tester) async {
    await pump(
      tester,
      sharing: true,
      call: const LiveKitState(
        connectionState: LiveKitConnectionState.connected,
        currentChannelId: 'vc-1',
      ),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Watch stream'), findsOneWidget);
  });

  testWidgets('the card carries quick controls for them', (tester) async {
    await pump(tester, sharing: true);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();

    expect(find.text('VOLUME'), findsOneWidget);
    expect(find.byTooltip('Mute for you'), findsOneWidget);
    expect(find.byTooltip('Hide my voice from them'), findsOneWidget);
    // Moderation needs the permission and a call shared with them.
    expect(find.byTooltip('Server mute'), findsNothing);

    // A press is a toggle that leaves the card open.
    await tester.tap(find.byTooltip('Mute their soundboard'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unmute their soundboard'), findsOneWidget);
  });

  testWidgets('Enter in the message box sends them a DM', (tester) async {
    await pump(tester, sharing: true);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();

    final box = find.widgetWithText(TextField, 'Message Alice');
    await tester.enterText(box, 'nice stream');
    // Shift+Enter is a new line, not a send.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    expect(dms.sent, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(dms.sent, ['alice: nice stream']);
    // Let the sent toast run out.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('says who they are: roles, a Bot tag, a time-out', (
    tester,
  ) async {
    await pump(
      tester,
      sharing: false,
      members: ServerMembersState(
        loaded: true,
        known: {
          'alice': ServerMember(
            id: 'alice',
            username: 'alice_bot',
            displayName: 'Alice',
            permissions: const UserPermissions(),
            isBot: true,
            timedOutUntil: DateTime.now().add(const Duration(hours: 1)),
          ),
        },
        memberRoles: const {
          'alice': [Role(id: 'r', name: 'Mods', position: 1, permissions: 0)],
        },
      ),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();

    expect(find.text('@alice_bot'), findsOneWidget);
    expect(find.text('BOT'), findsOneWidget);
    expect(find.text('MODS'), findsOneWidget);
    expect(find.textContaining('Timed out until'), findsOneWidget);
    // A bot has no soundboard to turn down, and is not called.
    expect(find.byTooltip('Mute their soundboard'), findsNothing);
    expect(find.byTooltip('Call'), findsNothing);
    // Nobody here moderates.
    expect(find.text('MODERATION'), findsNothing);
  });

  testWidgets('says what they are playing, over their handle', (tester) async {
    await pump(
      tester,
      sharing: false,
      presence: const ChannelPresenceState(playing: {'alice': 'Dota 2'}),
      members: ServerMembersState(
        loaded: true,
        known: {
          'alice': ServerMember(
            id: 'alice',
            username: 'alice',
            displayName: 'Alice',
            permissions: const UserPermissions(),
          ),
        },
      ),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Playing Dota 2'), findsOneWidget);
    expect(find.text('@alice'), findsNothing);
  });

  testWidgets('a share says so before the game does', (tester) async {
    await pump(
      tester,
      sharing: true,
      presence: const ChannelPresenceState(playing: {'alice': 'Dota 2'}),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Sharing their screen'), findsOneWidget);
    expect(find.text('Playing Dota 2'), findsNothing);
  });

  testWidgets('says how they are in the call, in words', (tester) async {
    final app = AppCubit()
      ..setParticipants(const [
        ParticipantInfo(
          identity: 'alice~d1',
          userId: 'alice',
          name: 'Alice',
          isDeafened: true,
          isMicrophoneEnabled: false,
        ),
      ]);
    await pump(tester, sharing: false, app: app);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();

    expect(find.text('Deafened'), findsOneWidget);
    // Deafened already says the microphone is off.
    expect(find.text('Muted'), findsNothing);
  });

  testWidgets('a lone moderation button says what it does', (tester) async {
    // An admin cannot be muted, deafened or disconnected, which leaves Move
    // on its own — with room for its name.
    await pump(
      tester,
      sharing: false,
      moderator: true,
      members: ServerMembersState(
        loaded: true,
        known: {
          'alice': ServerMember(
            id: 'alice',
            username: 'alice',
            displayName: 'Alice',
            permissions: UserPermissions(isServerAdmin: true),
          ),
        },
      ),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();

    expect(find.text('MODERATION'), findsOneWidget);
    expect(find.text('Move to'), findsOneWidget);
    expect(find.text('Disconnect'), findsNothing);
    expect(find.byTooltip('Server mute'), findsNothing);
  });

  group('from a members-sidebar row', () {
    testWidgets('a well opens it, and it finds their call and their share', (
      tester,
    ) async {
      final watched = await pump(
        tester,
        sharing: null,
        channelId: null,
        inkWell: true,
        moderator: true,
        presence: const ChannelPresenceState(
          channelPresence: {
            'vc-2': [
              PresenceUser(
                userId: 'alice',
                displayName: 'Alice',
                isSharingScreen: true,
              ),
            ],
          },
        ),
      );
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      expect(find.text('Sharing their screen'), findsOneWidget);
      // In a call, so a moderator can move them or disconnect them.
      expect(find.byTooltip('Move to'), findsOneWidget);
      expect(find.byTooltip('Disconnect'), findsOneWidget);

      await tester.tap(find.text('Join and watch'));
      await tester.pumpAndSettle();
      expect(watched, ['alice in vc-2']);
    });

    testWidgets('somebody in this device\'s call is read from it', (
      tester,
    ) async {
      final app = AppCubit()
        ..setParticipants(const [
          ParticipantInfo(
            identity: 'alice~d1',
            userId: 'alice',
            name: 'Alice',
            isSharingScreen: true,
          ),
        ]);
      await pump(
        tester,
        sharing: null,
        channelId: null,
        app: app,
        call: const LiveKitState(
          connectionState: LiveKitConnectionState.connected,
          currentChannelId: 'vc-1',
        ),
      );
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      expect(find.text('Watch stream'), findsOneWidget);
    });

    testWidgets('somebody in no call: no Watch, nothing to moderate', (
      tester,
    ) async {
      await pump(
        tester,
        sharing: null,
        channelId: null,
        inkWell: true,
        moderator: true,
      );
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Mute for you'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Message Alice'), findsOneWidget);
      expect(find.text('Join and watch'), findsNothing);
      expect(find.text('MODERATION'), findsNothing);
    });
  });

  group('where the card goes', () {
    const window = Size(800, 600);
    const card = Size(248, 340);

    test('beside its row, centred on it', () {
      const layout = MemberCardLayout(
        anchor: Rect.fromLTWH(10, 250, 240, 32),
        side: MemberCardSide.right,
      );
      expect(
        layout.getPositionForChild(window, card),
        Offset(250 + MemberCardLayout.gap, 266 - card.height / 2),
      );
    });

    test('to the left of a row in the members sidebar', () {
      const layout = MemberCardLayout(
        anchor: Rect.fromLTWH(550, 250, 240, 32),
        side: MemberCardSide.left,
      );
      expect(
        layout.getPositionForChild(window, card),
        Offset(550 - MemberCardLayout.gap - card.width, 266 - card.height / 2),
      );
    });

    test('pushed down from the top and up from the foot', () {
      const top = MemberCardLayout(
        anchor: Rect.fromLTWH(10, 0, 240, 32),
        side: MemberCardSide.right,
      );
      expect(top.getPositionForChild(window, card).dy, MemberCardLayout.margin);
      const foot = MemberCardLayout(
        anchor: Rect.fromLTWH(10, 568, 240, 32),
        side: MemberCardSide.right,
      );
      expect(
        foot.getPositionForChild(window, card).dy,
        window.height - card.height - MemberCardLayout.margin,
      );
    });

    test('under its row on a phone, inside the screen', () {
      const layout = MemberCardLayout(
        anchor: Rect.fromLTWH(0, 100, 390, 32),
        side: MemberCardSide.below,
      );
      final at = layout.getPositionForChild(const Size(390, 844), card);
      expect(at.dx, (390 - card.width) / 2);
      expect(at.dy, 132 + MemberCardLayout.gap / 2);
    });
  });

  test('a stream asked for is forgotten with the call', () {
    const connected = LiveKitState(
      connectionState: LiveKitConnectionState.connected,
    );
    final asked = connected.copyWith(streamToOpen: 'alice~d_screenshare');
    expect(asked.streamToOpen, 'alice~d_screenshare');
    expect(
      asked
          .copyWith(connectionState: LiveKitConnectionState.disconnected)
          .streamToOpen,
      isNull,
    );
    expect(asked.copyWith(clearStreamToOpen: true).streamToOpen, isNull);
  });
}
