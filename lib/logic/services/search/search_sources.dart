import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../../data/apis/channel_messages_api.dart';
import '../../../data/apis/dms_api.dart';
import '../../../data/apis/members_api.dart';
import '../../../data/apis/message_changes_api.dart';
import '../../../data/changes_unavailable.dart';
import '../../../data/classes/api_response.dart';
import '../../../data/classes/chat_message.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/message_changes.dart';
import '../../../data/classes/server.dart';
import '../../../data/enums/channel_type.dart';
import '../../../data/repositories/central_dm_repository.dart';
import '../../../data/repositories/session_repository.dart';
import '../../../supabase_config.dart';
import '../../cubits/vault/vault_cubit.dart';
import '../channel_keyring.dart';
import '../channel_rows.dart';
import '../dm_rows.dart';
import 'search_backfill.dart';
import 'search_catch_up.dart';

part 'search_server_source.dart';
part 'search_central_source.dart';

/// The real servers and central, for [SearchCatchUp] and [SearchBackfill]:
/// their change calls and page reads, and rows opened the way the chat opens
/// them ([ChannelRows], [DmRows]), with keys fetched here since no chat need
/// be open.
class AppSearchSources implements CatchUpSources, BackfillSources {
  final SessionRepository _session;
  final VaultCubit _vault;
  final CentralDmRepository _central;
  final String? Function() _myHandle;
  final CryptoRepository _crypto;

  AppSearchSources({
    required SessionRepository session,
    required VaultCubit vault,
    required CentralDmRepository central,
    required String? Function() myHandle,
    CryptoRepository? crypto,
  }) : _session = session,
       _vault = vault,
       _central = central,
       _myHandle = myHandle,
       _crypto = crypto ?? CryptoRepository();

  /// A new one each time: the keys it fetches are kept for its one run.
  _ServerSource? _server(String serverId) {
    final server = _session.serverById(serverId);
    if (server == null || server.user == null) return null;
    return _ServerSource(server, _session, _vault, _crypto);
  }

  _CentralSource? _centralSource() {
    final me = _central.currentUser?.id;
    final handle = _myHandle();
    if (me == null || handle == null) return null;
    return _CentralSource(me, handle, _central, _vault, _crypto);
  }

  @override
  CatchUpSource? serverSource(String serverId) => _server(serverId);

  @override
  CatchUpSource? centralSource() => _centralSource();

  @override
  BackfillSource? backfillServer(String serverId) => _server(serverId);

  @override
  BackfillSource? backfillCentral() => _centralSource();

  @override
  BackfillSource? backfillFor(MessageCacheSlot slot) {
    if (slot.scope == MessageCacheSlot.centralScope) return _centralSource();
    for (final server in _session.servers) {
      final scopes = MessageCacheSlot.scopesOfServer(
        server.supabaseUrl,
        server.id,
      );
      if (scopes.contains(slot.scope)) return _server(server.id);
    }
    return null;
  }
}

/// A page answer as [BackfillPage], or the refusal thrown.
BackfillPage _pageOf(APIResponse response) {
  if (!response.success) throw ChangesUnavailable(response.errorCode);
  final data = response.data as Map<String, dynamic>;
  return (
    rows: (data['messages'] as List? ?? const []).cast<Map<String, dynamic>>(),
    hasMore: data['has_more'] == true,
  );
}

/// The rows of a by-id read, or the refusal thrown.
List<Map<String, dynamic>> _rowsOf(APIResponse response) =>
    _pageOf(response).rows;

/// The newest message id a conversation list's row carries.
int? _lastIdOf(Map<String, dynamic> row) =>
    int.tryParse('${(row['last_message'] as Map?)?['id'] ?? ''}');

/// A DM key from the other person's published chat key, or null when they
/// have none (their messages are then locked, as in the chat).
Future<Uint8List?> _dmKey(
  CryptoRepository crypto,
  VaultCubit vault,
  String host,
  String? theirKeyB64,
) async {
  final theirKey = CryptoRepository.chatPublicKeyOrNull(theirKeyB64);
  if (theirKey == null || vault.state.masterSeed == null) return null;
  final identity = await vault.getChatIdentityForHost(host);
  return crypto.deriveDmKey(
    myKeyPair: identity.keyPair,
    theirPublicKey: theirKey,
  );
}
