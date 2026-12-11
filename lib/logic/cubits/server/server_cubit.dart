import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:json_annotation/json_annotation.dart';

import '../../../data/apis/ownership_api.dart';
import '../../../data/apis/push_api.dart';
import '../../../data/classes/channel.dart';
import '../../../data/classes/console_update.dart';
import '../../../data/classes/livekit_node.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/notice.dart';
import '../../../data/classes/server.dart';
import '../../../data/classes/server_details.dart';
import '../../../data/classes/server_limits.dart';
import '../../../data/classes/server_user.dart';
import '../../../data/classes/user_permissions.dart';
import '../../../data/enums/leave_outcome.dart';
import '../../../data/repositories/secure_storage_repository.dart';
import '../../../data/repositories/server_db.dart';
import '../../../data/repositories/server_session.dart';
import '../../../data/repositories/session_repository.dart';
import '../../helper_methods.dart';
import '../../services/backup_merge.dart';
import '../../services/coalesced_refresh.dart';
import '../../services/hydrated_keys.dart';
import '../../services/message_cache.dart';
import '../../services/push_service.dart';
import '../../services/push_wake/wake_index.dart';
import '../../services/search/search_index.dart';
import '../../services/server_import_merge.dart';

part 'server_crud.dart';
part 'server_cubit.g.dart';
part 'server_details.dart';
part 'server_selection.dart';
part 'server_state.dart';

/// Over the cubit-hub budget and one job: the servers this identity has
/// joined — the list, the selection, and keeping each row current. The parts
/// hold joining and leaving, selecting, and re-reading a server; what is left
/// here is what they share — the session's logins landed on the list, the push
/// snapshot, and the one place a server's row is updated.
///
/// The calls a feature makes to a server are its own class in `data/apis/`.
class ServerCubit extends HydratedCubit<ServerState>
    with _ServerCrudMixin, _ServerSelectionMixin, _ServerDetailsMixin {
  @override
  PushApi _pushOn(String serverId) => PushApi(_session.on(serverId));
  @override
  OwnershipApi _ownershipOn(String serverId) =>
      OwnershipApi(_session.on(serverId));

  /// Keeps the snapshot the push background isolate wakes up into in step with
  /// the server list. See [_refreshWakeIndex].
  final WakeIndexWriter _wakeIndex = WakeIndexWriter();

  /// Where the seed is, for the one thing here that needs it: unsealing a
  /// server's saved conversations to forget them.
  @override
  final SecureStorageRepository _storage = SecureStorageRepository();

  /// Called after the server list changes — wired to cloud auto-backup.
  @override
  void Function()? _onServersChanged;

  void setOnServersChanged(void Function() callback) {
    _onServersChanged = callback;
  }

  /// Being signed in: every call's token, and getting a new one. This cubit
  /// publishes the server list into it and writes back what a re-login
  /// learns (see [SessionRepository]).
  @override
  final SessionRepository _session;
  late final StreamSubscription<SessionLogin> _logins;
  late final StreamSubscription<SessionDetails> _rereads;
  late final StreamSubscription<String> _gone;

  /// Whether the session was made here (a test), so closing ends it too.
  final bool _ownsSession;

  ServerCubit({SessionRepository? session})
    : _session = session ?? SessionRepository(),
      _ownsSession = session == null,
      super(const ServerState()) {
    _publishSession(state);
    _logins = _session.logins.listen(_onLogin);
    _rereads = _session.details.listen(_onDetails);
    _gone = _session.gone.listen(_onGone);
    if (PushService.isSupported) {
      PushService.instance.token.addListener(_onPushToken);
      _onPushToken();
      // Hydration is not a change, so the first snapshot has to be written
      // here or a launch that changes nothing would leave the isolate with
      // whatever an older run left behind.
      _refreshWakeIndex(state);
    }
  }

  /// A fixed name, not the class's: see [HydratedKeys].
  @override
  String get storagePrefix => HydratedKeys.server;

  /// FCM hands the token over asynchronously and replaces it whenever it
  /// pleases, so registration is driven by the token rather than by startup —
  /// a stale one is a phone that has gone quiet without anyone noticing.
  void _onPushToken() {
    for (final server in state.servers) {
      unawaited(_pushOn(server.id).registerDevice());
    }
  }

  /// Leave the push background isolate a snapshot of the server list.
  ///
  /// It is woken into a process that shares nothing with this one — no cubits,
  /// no hydrated storage — and cannot ask which servers this device is on. So
  /// the app writes it down. Only the fields a wake actually reads, and only
  /// when one of them has changed: the state emits on every token refresh and
  /// every selection, and neither is news to a sleeping isolate.
  ///
  /// Takes the state rather than reading it: `onChange` runs *before* the new
  /// state is installed, so the field would still hold the old list.
  void _refreshWakeIndex(ServerState current) {
    if (!PushService.isSupported) return;
    unawaited(
      _wakeIndex.update(
        WakeIndex(
          servers: [
            for (final server in current.servers)
              if (server.user != null)
                WakeServer(
                  id: server.id,
                  name: server.name,
                  supabaseUrl: server.supabaseUrl,
                  anonKey: server.supabaseKey ?? '',
                  userId: server.user!.id,
                  username: server.user!.username,
                  keyVersion: server.keyVersion,
                  channels: {
                    for (final channel in server.channels)
                      channel.id: channel.name,
                  },
                ),
          ],
        ),
      ),
    );
  }

  @override
  void onChange(Change<ServerState> change) {
    super.onChange(change);
    _publishSession(change.nextState);
    _refreshWakeIndex(change.nextState);
  }

  void _publishSession(ServerState state) => _session.publish(
    servers: state.servers,
    selectedServerId: state.selectedServerId,
  );

  /// A re-login's token and the server's reply, written onto the server.
  void _onLogin(SessionLogin login) {
    if (isClosed) return;
    applyServerDetails(login.serverId, login.details, token: login.token);
  }

  /// A feature's API re-read a server after a write that moved it.
  void _onDetails(SessionDetails read) {
    if (isClosed) return;
    applyServerDetails(read.serverId, read.details);
  }

  /// A background sign-in found a server gone, as opening it would have.
  void _onGone(String serverId) {
    if (isClosed) return;
    for (final server in state.servers) {
      if (server.id == serverId) return _forgetGoneServer(server);
    }
  }

  @override
  Future<void> close() async {
    PushService.instance.token.removeListener(_onPushToken);
    await _logins.cancel();
    await _rereads.cancel();
    await _gone.cancel();
    if (_ownsSession) await _session.dispose();
    return super.close();
  }

  // ── Token auto-refresh helpers ────────────────────────────

  /// Silent SIWS re-login for the selected server.
  Future<String?> reAuthenticate() {
    final id = state.selectedServerId;
    if (id == null) return Future.value(null);
    return reAuthenticateServer(id);
  }

  /// Silent SIWS re-login for any joined server; see
  /// [SessionRepository.reAuthenticate].
  Future<String?> reAuthenticateServer(String serverId) =>
      _session.reAuthenticate(serverId);

  // ── Update (shared by selection, API, and token-refresh) ───

  @override
  void updateServer(
    String serverId, {
    String? name,
    String? iconPath,
    String? supabaseKey,
    String? livekitUrl,
    String? token,
    String? keyVersion,
    ServerUser? user,
    List<Channel>? channels,
    ServerLimits? limits,
    int? storageUsed,
    int? maxFileBytes,
    List<LiveKitNode>? livekitNodes,
    ConsoleUpdate? consoleUpdate,
    bool clearUser = false,
    bool clearIcon = false,
    bool clearConsoleUpdate = false,
  }) {
    final updated = state.servers.map((s) {
      if (s.id != serverId) return s;
      return s.copyWith(
        name: name,
        iconPath: iconPath,
        supabaseKey: supabaseKey,
        livekitUrl: livekitUrl,
        token: token,
        keyVersion: keyVersion,
        user: user,
        channels: channels,
        limits: limits,
        storageUsed: storageUsed,
        maxFileBytes: maxFileBytes,
        livekitNodes: livekitNodes,
        consoleUpdate: consoleUpdate,
        clearUser: clearUser,
        clearIcon: clearIcon,
        clearConsoleUpdate: clearConsoleUpdate,
      );
    }).toList();
    emit(state.copyWith(servers: updated));
  }

  /// Land a whole `get_server_details()` reply on a server.
  ///
  /// Every path that asks the question goes through here, because the ones
  /// that picked fields out by hand each picked a different subset — and the
  /// fields nobody picked (the operator's limits, `storage_used`) were exactly
  /// the ones with no other way in. [ServerDetails] leaves anything the reply
  /// omitted as null and `copyWith` leaves a null alone, so a partial reply
  /// still cannot overwrite what we already knew.
  @override
  void applyServerDetails(
    String serverId,
    ServerDetails details, {
    String? token,
  }) {
    // Our own row says we left, on another device: drop the server the way
    // a deleted one is dropped, rather than draw it shut.
    if (details.user?.hasLeft ?? false) {
      final server = state.serverById(serverId);
      if (server != null) _forgetLeftServer(server);
      return;
    }
    updateServer(
      serverId,
      token: token,
      name: details.name,
      iconPath: details.iconPath,
      clearIcon: details.iconStated && details.iconPath == null,
      livekitUrl: details.livekitUrl,
      supabaseKey: details.supabaseKey,
      user: details.user,
      channels: details.channels,
      limits: details.limits,
      storageUsed: details.storageUsed,
      maxFileBytes: details.maxFileBytes,
      livekitNodes: details.livekitNodes,
      consoleUpdate: details.consoleUpdate,
      clearConsoleUpdate:
          details.consoleUpdateStated && details.consoleUpdate == null,
    );
  }

  // ── Hydration ─────────────────────────────────────────────

  /// Reads the persisted list back, with any server it holds twice dropped.
  ///
  /// The healing half of the `(supabaseUrl, id)` fix: a device that imported
  /// a backup under the old URL match came out holding the same server
  /// several times, and nothing in the app can undo that — every write path
  /// maps by id and updates all the copies, and leaving removes them all
  /// together. Doing it here means such a device comes right on its next
  /// launch rather than carrying the rail entries forever.
  @override
  ServerState? fromJson(Map<String, dynamic> json) {
    final restored = ServerState.fromJson(json);
    final servers = ServerImportMerge.deduplicate(restored.servers);
    return servers.length == restored.servers.length
        ? restored
        : restored.copyWith(servers: servers);
  }

  @override
  Map<String, dynamic>? toJson(ServerState state) => state.toJson();

  /// Returns a serializable snapshot of the current server list for backup.
  /// Intentionally excludes [Server.token] and [Server.tokenIssuedAt].
  @override
  ServerManifest getServersForExport() {
    return ServerManifest(
      servers: state.servers
          .map(
            (s) => {
              'id': s.id,
              'name': s.name,
              'iconUrl': s.iconPath,
              'supabaseUrl': s.supabaseUrl,
              'supabaseKey': s.supabaseKey,
              'livekitUrl': s.livekitUrl,
              'keyVersion': s.keyVersion,
            },
          )
          .toList(),
      orderClock: state.orderClock,
    );
  }

  // ── Dev helpers ───────────────────────────────────────────

  /// Longest a reset waits on the servers to forget this device.
  static const Duration forgetDeviceWait = Duration(seconds: 5);

  /// Wipes all persisted server state: signing out of this device, and
  /// resetting the vault.
  ///
  /// Each server is asked first to stop waking this device, as leaving one
  /// does, while the list still holds its token and the seed can still sign
  /// in again — the vault goes right after. Not for long: a server that does
  /// not answer must not keep anybody from leaving.
  Future<void> reset() async {
    await Future.wait([
      for (final server in state.servers) _pushOn(server.id).forgetDevice(),
    ]).timeout(forgetDeviceWait, onTimeout: () => const []).catchError((
      Object e,
    ) {
      HelperMethods.printDebug('[Server] forgetting this device failed: $e');
      return const <void>[];
    });
    _session.members.clear();
    await clear();
    emit(const ServerState());
  }
}
