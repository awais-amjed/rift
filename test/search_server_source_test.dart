import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:rift/data/changes_unavailable.dart';
import 'package:rift/data/classes/api_response.dart';
import 'package:rift/data/classes/message_cache_slot.dart';
import 'package:rift/data/classes/server.dart';
import 'package:rift/data/classes/server_user.dart';
import 'package:rift/data/classes/user_permissions.dart';
import 'package:rift/data/enums/auth_status.dart';
import 'package:rift/data/repositories/central_dm_repository.dart';
import 'package:rift/data/repositories/server_repository.dart';
import 'package:rift/data/repositories/session_repository.dart';
import 'package:rift/logic/cubits/vault/vault_cubit.dart';
import 'package:rift/logic/services/search/search_sources.dart';
import 'package:rift_crypto/rift_crypto.dart';

/// A server's side of the search index reading channel rows it was not open
/// on: the keys are read first, and a read that did not answer is not "this
/// member holds no key". Taken for that, a whole page, or every message that
/// rang, went into the index locked, and stayed unsearchable until restart.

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

class _UnlockedVault extends VaultCubit {
  _UnlockedVault() {
    emit(
      VaultState(
        status: AuthStatus.unlocked,
        masterSeed: CryptoRepository.toBase64(
          Uint8List.fromList(List.filled(32, 7)),
        ),
      ),
    );
  }
}

/// `get_channel_key` answering [answer], or failing while it is null.
class _KeyServer extends ServerRepository {
  Map<String, dynamic>? answer;

  @override
  Future<APIResponse> getChannelKey(
    String supabaseUrl, {
    required String anonKey,
    String? bearerToken,
    required String channelId,
  }) async => answer == null
      ? APIResponse.error('offline', errorCode: 'network_error')
      : APIResponse.success(answer);
}

const _url = 'https://keys.invalid';

final _server = Server(
  id: 'server',
  name: 'server',
  supabaseUrl: _url,
  token: 'token',
  user: const ServerUser(
    id: 'me',
    username: 'me',
    displayName: 'Me',
    permissions: UserPermissions(),
  ),
);

final _slot = MessageCacheSlot.channel(
  supabaseUrl: _url,
  serverId: 'server',
  channelId: 'c',
);

final _row = <String, dynamic>{
  'id': 1,
  'channel_id': 'c',
  'key_version': 2,
  'sender_id': 'other',
  'sender_name': 'Other',
  'sender_public_key': 'AAAA',
  'created_at': '2026-12-01T00:00:00Z',
};

void main() {
  setUp(() => HydratedBloc.storage = _MemoryStorage());

  late _KeyServer keys;
  late AppSearchSources sources;

  setUp(() {
    keys = _KeyServer();
    final session = SessionRepository(servers: keys)
      ..publish(servers: [_server], selectedServerId: 'server');
    sources = AppSearchSources(
      session: session,
      vault: _UnlockedVault(),
      central: CentralDmRepository(),
      myHandle: () => null,
    );
  });

  test('a key read that failed refuses the page', () async {
    final source = sources.serverSource('server')!;
    await expectLater(
      source.decryptPage(_slot, [_row]),
      throwsA(isA<ChangesUnavailable>()),
    );
  });

  test('the keys are asked again after a failed read', () async {
    final source = sources.serverSource('server')!;
    await expectLater(
      source.decryptPage(_slot, [_row]),
      throwsA(isA<ChangesUnavailable>()),
    );
    keys.answer = {
      'current_version': 2,
      'my_keys': const [],
      'members_missing': const [],
    };
    final opened = await source.decryptPage(_slot, [_row]);
    expect(opened.single.isLocked, isTrue);
  });

  test('a member holding no key gets its rows locked, not refused', () async {
    keys.answer = {
      'current_version': 2,
      'my_keys': const [],
      'members_missing': const [],
    };
    final opened = await sources.serverSource('server')!.decryptPage(_slot, [
      _row,
    ]);
    expect(opened.single.isLocked, isTrue);
  });
}
