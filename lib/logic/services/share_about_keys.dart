import 'dart:typed_data';

import 'package:rift_crypto/rift_crypto.dart';

import '../../data/repositories/session_repository.dart';
import '../cubits/livekit/livekit_cubit.dart';
import '../cubits/vault/vault_cubit.dart';
import 'channel_keyring.dart';

/// The channel keys a server's share descriptions open with (#24).
///
/// The call's channel is answered from the call's own ring, which follows its
/// rotations. Any other channel gets a read-only ring of its own, as a
/// reviewer's reports do (`ReportedMessageOpener`): fetched once, asked again
/// only for a version it lacks, and not more than once a [missWait] for a
/// version the server would not give, so a share in a channel this device
/// holds no key for costs one read a minute, not one per broadcast.
class ShareAboutKeys {
  final String _serverId;
  final SessionRepository _session;
  final VaultCubit _vaultCubit;
  final LiveKitCubit _livekitCubit;
  final CryptoRepository _crypto;
  final Duration missWait;
  final Map<String, ChannelKeyring> _rings = {};
  final Map<String, DateTime> _missedAt = {};

  /// A read under way, by channel, which a second share there waits on
  /// rather than asking again.
  final Map<String, Future<void>> _reading = {};

  ShareAboutKeys({
    required String serverId,
    required SessionRepository session,
    required VaultCubit vaultCubit,
    required LiveKitCubit livekitCubit,
    required CryptoRepository crypto,
    this.missWait = const Duration(seconds: 55),
  }) : _serverId = serverId,
       _session = session,
       _vaultCubit = vaultCubit,
       _livekitCubit = livekitCubit,
       _crypto = crypto;

  Future<Uint8List?> keyFor(String channelId, int version) async {
    if (_livekitCubit.state.callServerId == _serverId) {
      final inCall = _livekitCubit.callKeyAt(channelId, version);
      if (inCall != null) return inCall;
    }
    final ring = _rings[channelId] ??= ChannelKeyring(
      session: _session,
      vaultCubit: _vaultCubit,
      crypto: _crypto,
    );
    final held = ring.keys[version];
    if (held != null) return held;
    final asked = '$channelId:$version';
    final missed = _missedAt[asked];
    final now = DateTime.now();
    if (missed != null && now.difference(missed) < missWait) return null;
    final reading = _reading[channelId] ??= ring
        .absorbNewVersions(channelId, serverId: _serverId)
        // A block, not an arrow: `remove` hands back this very future, and
        // `whenComplete` waits on a future its callback returns, so the read
        // waited on itself for ever.
        .whenComplete(() {
          _reading.remove(channelId);
        });
    await reading;
    final key = ring.keys[version];
    if (key == null) {
      _missedAt[asked] = now;
    } else {
      _missedAt.remove(asked);
    }
    return key;
  }
}
