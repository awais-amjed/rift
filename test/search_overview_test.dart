import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/classes/server_user.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/logic/services/search/search_overview.dart';

Server _server(String id) => Server(
  id: id,
  name: 'Server $id',
  supabaseUrl: 'https://$id.test',
  token: 't',
);

String _scope(Server s) => MessageCacheSlot.serverScope(s.supabaseUrl, s.id);

void main() {
  final a = _server('a');
  final b = _server('b');
  final c = _server('c');
  final d = _server('d');

  test('those needing an update first, then unchecked, then searchable', () {
    final rows = SearchOverview.rows(
      servers: [a, b, c, d],
      counts: const {},
      answers: {_scope(a): true, _scope(b): null, _scope(c): false},
      central: null,
    );
    expect(rows.map((r) => (r.server?.id, r.state)), [
      ('c', SearchServerState.needsUpdate),
      ('b', SearchServerState.notChecked),
      ('d', SearchServerState.notChecked),
      ('a', SearchServerState.searchable),
    ]);
  });

  test("a server's count is its channels' and its DMs'", () {
    final rows = SearchOverview.rows(
      servers: [a],
      counts: {
        _scope(a): 30,
        MessageCacheSlot.serverDmScope(a.supabaseUrl, a.id): 12,
        MessageCacheSlot.centralScope: 99,
      },
      answers: {_scope(a): true},
      central: null,
    );
    expect(rows.single.messages, 42);
  });

  test('Rift DMs are a row once central has answered', () {
    List<SearchServerRow> rows(bool? central) => SearchOverview.rows(
      servers: [a],
      counts: const {MessageCacheSlot.centralScope: 7},
      answers: {_scope(a): true},
      central: central,
    );
    expect(rows(null), hasLength(1));
    final dms = rows(true).last;
    expect(dms.server, isNull);
    expect(dms.state, SearchServerState.searchable);
    expect(dms.messages, 7);
    expect(rows(false).first.server, isNull);
    expect(rows(false).first.state, SearchServerState.needsUpdate);
  });

  test('a server you are banned from is left out', () {
    final banned = Server(
      id: 'x',
      name: 'Banned',
      supabaseUrl: 'https://x.test',
      token: 't',
      user: const ServerUser(
        id: 'me',
        username: 'me',
        displayName: 'Me',
        permissions: UserPermissions(),
        isBanned: true,
      ),
    );
    final rows = SearchOverview.rows(
      servers: [banned, a],
      counts: const {},
      answers: {_scope(a): true},
      central: null,
    );
    expect(rows.map((r) => r.server?.id), ['a']);
  });

  test('counts those needing an update', () {
    final rows = SearchOverview.rows(
      servers: [a, b],
      counts: const {},
      answers: {_scope(a): false, _scope(b): false},
      central: true,
    );
    expect(SearchOverview.needingUpdate(rows), 2);
  });
}
