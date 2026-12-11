import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/classes/server_user.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/services/search/search_backfill.dart';
import 'package:rift/logic/services/search/search_catch_up.dart';
import 'package:rift/logic/services/search/search_catch_up_schedule.dart';

/// Records which servers were caught up, and answers as a run that found
/// nothing to ask.
class _CatchUp implements SearchCatchUp {
  final List<String> asked = [];

  @override
  Future<bool> server(String serverId) async {
    asked.add(serverId);
    return false;
  }

  @override
  Future<bool> central() async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Backfill implements SearchBackfill {
  @override
  void start() {}

  @override
  void stop() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Server _server(String id, {bool signedIn = true}) => Server(
  id: id,
  name: id,
  supabaseUrl: 'https://$id.test',
  token: signedIn ? 't' : '',
  user: signedIn
      ? const ServerUser(
          id: 'me',
          username: 'me',
          displayName: 'Me',
          permissions: UserPermissions(),
        )
      : null,
);

void main() {
  test('a server on the list catches up once it is signed in', () async {
    // After a sign-in on a new device the account's servers are listed
    // before each has signed in, and the catch-up can do nothing for one
    // until it has. Waiting for the ten-minute run left search empty, and
    // every page opened in between unkept.
    final session = SessionRepository();
    final catchUp = _CatchUp();
    final schedule = SearchCatchUpSchedule(
      catchUp: catchUp,
      backfill: _Backfill(),
      session: session,
    );
    schedule.start();
    await pumpEventQueue();

    session.publish(servers: [_server('S', signedIn: false)]);
    await pumpEventQueue();
    final before = catchUp.asked.where((id) => id == 'S').length;

    session.publish(servers: [_server('S')]);
    await pumpEventQueue();

    expect(catchUp.asked.where((id) => id == 'S').length, before + 1);

    // Nothing more for a list that changes in other ways.
    session.publish(servers: [_server('S')]);
    await pumpEventQueue();
    expect(catchUp.asked.where((id) => id == 'S').length, before + 1);
    schedule.stop();
  });
}
