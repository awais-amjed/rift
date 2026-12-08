import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rift_crypto/rift_crypto.dart';

import '../../logic/helper_methods.dart';
import '../../logic/services/server_realtime.dart';
import '../../logic/services/sign_in_retries.dart';
import '../../logic/services/siws_sign_in.dart';
import '../classes/api_response.dart';
import '../classes/server.dart';
import '../classes/server_details.dart';
import '../enums/error_code.dart';
import '../member_cache.dart';
import '../server_clocks.dart';
import 'attachment_repository.dart';
import 'avatar_repository.dart';
import 'secure_storage_repository.dart';
import 'server_db.dart';
import 'server_icon_repository.dart';
import 'server_repository.dart';
import 'server_session.dart';
import 'voice_region_probe.dart';

/// A silent re-login that worked: the token it minted, and the server's own
/// account of itself that came back with it.
typedef SessionLogin = ({String serverId, String token, ServerDetails details});

/// A server's own account of itself, read again after a write that moved it.
typedef SessionDetails = ({String serverId, ServerDetails details});

/// Over the repository budget and one job: a call to one of this identity's
/// servers, from picking the server to the token, the retry and the re-read.
///
/// Being signed in to the servers this identity has joined: which server is
/// selected, each one's token, and getting a new token when one runs out.
///
/// The server list itself belongs to `ServerCubit`, which saves it; this
/// holds the copy it [publish]es on every change, so anything that only needs
/// the selection or a token can read it here instead of reaching into the
/// cubit. Signing in again needs nothing from the vault but the seed, which is
/// read from secure storage as the vault itself reads it.
///
/// A new token lands in the list by way of [logins]: the cubit hears each one
/// and writes it, with the details that came back, onto the server. The
/// stream is synchronous, so by the time [reAuthenticate] answers the list
/// already holds the token it returns.
class SessionRepository {
  final ServerRepository _servers;
  final AttachmentRepository _attachments;
  final AvatarRepository _avatars;
  final ServerIconRepository _icons;
  final CryptoRepository _crypto;
  final SecureStorageRepository _storage;

  SessionRepository({
    ServerRepository? servers,
    AttachmentRepository? attachments,
    AvatarRepository? avatars,
    ServerIconRepository? icons,
    CryptoRepository? crypto,
    SecureStorageRepository? storage,
  }) : _servers = servers ?? ServerRepository(),
       _attachments = attachments ?? AttachmentRepository(),
       _avatars = avatars ?? AvatarRepository(),
       _icons = icons ?? ServerIconRepository(),
       _crypto = crypto ?? CryptoRepository(),
       _storage = storage ?? SecureStorageRepository();

  // ── The servers ───────────────────────────────────────────

  List<Server> _list = const [];
  String? _selectedId;

  /// The repository every call to a server goes through. One, shared, so
  /// each server's database client is made once rather than per feature.
  ServerRepository get repository => _servers;

  /// The same for a server's stored files, which keep their own HTTP client.
  AttachmentRepository get attachments => _attachments;

  /// And for the members' pictures.
  AvatarRepository get avatars => _avatars;

  /// And for the servers' own icons.
  ServerIconRepository get icons => _icons;

  List<Server> get servers => _list;
  String? get selectedServerId => _selectedId;
  Server? get selectedServer =>
      _selectedId == null ? null : serverById(_selectedId!);

  Server? serverById(String serverId) {
    for (final server in _list) {
      if (server.id == serverId) return server;
    }
    return null;
  }

  /// The server that lists [channelId], the selected one first.
  ///
  /// Where a voice call is, which is not always where the person is looking:
  /// a moderator moves them, or Restart to update brings their call back,
  /// while they read another server.
  Server? serverWithChannel(String channelId) {
    bool lists(Server server) =>
        server.channels.any((channel) => channel.id == channelId);
    final selected = selectedServer;
    if (selected != null && lists(selected)) return selected;
    for (final server in _list) {
      if (lists(server)) return server;
    }
    return null;
  }

  /// [serverId]'s server, for the calls in `data/apis`. Every one of them
  /// names its server: none falls back on the selection, which a call
  /// outlives and a dialog about another server never meant.
  ServerSession on(String serverId) => ServerSession(this, serverId);

  /// Take the server list as it now stands. `ServerCubit` calls this from
  /// `onChange`, so the copy here is never a frame behind its state.
  void publish({required List<Server> servers, String? selectedServerId}) {
    _list = servers;
    _selectedId = selectedServerId;
    _retriesMade?.keepOnly({for (final server in servers) server.id});
    if (!_changes.isClosed) _changes.add(null);
  }

  // Not synchronous, unlike [logins]: `publish` runs before the cubit's new
  // state is installed, and a listener that read the cubit from in there
  // would see the old one. A microtask later, both agree.
  final _changes = StreamController<void>.broadcast();

  /// The list or the selection moved. Read what it now is from [servers]
  /// and [selectedServerId]; this only says when.
  Stream<void> get changes => _changes.stream;

  // ── The call's server ─────────────────────────────────────

  String? _callServerId;

  /// The server this device's call is on, voice channel or DM, while there is
  /// one. Published by `LiveKitCubit`, because the call outlives the
  /// selection: a member in a call on one server reads another, and what the
  /// call draws and does — whose pictures, which soundboard, which key — has
  /// to stay with the call's server, not follow them.
  Server? get callServer =>
      _callServerId == null ? null : serverById(_callServerId!);
  String? get callServerId => _callServerId;

  /// Take the call's server as it now stands, or null once there is no call.
  void publishCall(String? serverId) {
    if (serverId == _callServerId) return;
    _callServerId = serverId;
    if (!_callChanges.isClosed) _callChanges.add(null);
  }

  // Apart from [changes], whose listeners re-read the selection on every
  // tick and have nothing to do when only the call moves.
  final _callChanges = StreamController<void>.broadcast();

  /// [callServer] moved: a call started, ended, or went to another server.
  Stream<void> get callChanges => _callChanges.stream;

  /// Every server's one Realtime connection. Here because the session is
  /// what holds the servers and their tokens, which the connection follows
  /// as they rotate, and what every listener can reach without the cubit.
  late final ServerRealtime realtime = ServerRealtime(
    servers: _changes.stream.map((_) => _list),
    current: () => _list,
    onTokenRefused: (serverId) => unawaited(reAuthenticate(serverId)),
  );

  /// The servers that keep refusing to sign us in, tried again a few times
  /// and then only now and then — see [SignInRetries].
  SignInRetries get _retries => _retriesMade ??= SignInRetries(
    retry: (serverId) => unawaited(reAuthenticate(serverId)),
    sockets: realtime.unreachable,
  );
  SignInRetries? _retriesMade;

  /// The servers that cannot be reached: their socket is down, or signing
  /// in to them has failed until we stopped trying.
  ValueListenable<Set<String>> get unreachable => _retries.outOfReach;

  final _gone = StreamController<String>.broadcast();

  /// A server a background sign-in found gone (`ServerDb.serverGone`):
  /// deleted, or we were removed. `ServerCubit` forgets it, as it does one
  /// found gone when opened.
  Stream<String> get gone => _gone.stream;

  // ── Signing in ────────────────────────────────────────────

  final _logins = StreamController<SessionLogin>.broadcast(sync: true);

  /// Every silent re-login that worked, as it lands.
  Stream<SessionLogin> get logins => _logins.stream;

  /// In-flight re-logins keyed by server id, so concurrent callers (a
  /// proactive near-expiry refresh and a reactive retry) share one SIWS
  /// login and all see its result.
  final Map<String, Future<String?>> _refreshing = {};

  /// A fresh SIWS session on the server at [supabaseUrl], signed with the key
  /// the seed derives for that (host, server) pair. Shared by re-login and by
  /// first-time registration.
  Future<({String? accessToken, String? error})> signIn(
    String supabaseUrl, {
    required String serverId,
    String? anonKey,
  }) async {
    final seed = await _storage.getMasterSeed();
    if (seed == null) {
      return (accessToken: null, error: 'The vault has no master seed');
    }
    final identity = await _crypto.deriveServerIdentity(
      masterSeed: CryptoRepository.fromBase64(seed),
      host: Uri.parse(supabaseUrl).host,
      serverId: serverId,
    );
    // The host picks the *key*; it is deliberately not written into the signed
    // message, which names a fixed domain so a server can live at any address —
    // a LAN IP, a plain-http hostname — that GoTrue would otherwise reject.
    final response = await siwsSignIn(
      repository: _servers,
      crypto: _crypto,
      supabaseUrl: supabaseUrl,
      identity: identity,
      anonKey: anonKey,
    );
    clocks.heard(serverId, response.serverTime);
    if (!response.success) {
      return (accessToken: null, error: response.error);
    }
    final data = response.data as Map<String, dynamic>?;
    final accessToken = data?['access_token'] as String?;
    if (accessToken == null) {
      return (accessToken: null, error: 'Login returned no access token');
    }
    return (accessToken: accessToken, error: null);
  }

  /// Sign in to [server] again and ask it who we are there.
  ///
  /// Hands back the token and the details together, or the reason it did not
  /// work — `ServerDb.serverGone` among them, which the selection uses to
  /// notice a server deleted out from under it. [asked] is a sign-in somebody
  /// is waiting on, having opened the server: one that fails says at once
  /// that the server can't be reached ([SignInRetries]).
  Future<({String? token, ServerDetails? details, String? error})> login(
    Server server, {
    bool asked = false,
  }) async {
    final result = await signInAndAsk(server);
    if (result.token != null) {
      _retries.succeeded(server.id);
    } else if (result.error == ServerDb.serverGone) {
      _retries.forget(server.id);
    } else {
      _retries.failed(server.id, asked: asked);
    }
    return result;
  }

  /// The sign-in and the question themselves, with nothing kept of how it
  /// went — a test's stand-in for the server.
  @protected
  Future<({String? token, ServerDetails? details, String? error})> signInAndAsk(
    Server server,
  ) async {
    try {
      final login = await signIn(
        server.supabaseUrl,
        serverId: server.id,
        anonKey: server.supabaseKey,
      );
      final token = login.accessToken;
      if (token == null) {
        HelperMethods.printDebug(
          '[Session] sign-in to ${server.name} refused: ${login.error}',
        );
        return (token: null, details: null, error: login.error);
      }

      final details = await _servers.getServerDetails(
        server.supabaseUrl,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
      );
      // A login that cannot say who it logged in as has not succeeded, and
      // reporting it as one is how a deleted server became a room with no
      // channels signed in as "Guest": SIWS still works after the server is
      // gone — the GoTrue account outlives it — so the only thing that knows
      // is `get_server_details` coming back null. The transient case wants
      // the same answer for the opposite reason: the caller lands what comes
      // back, and an empty reply blanks a server that is merely unreachable.
      if (!details.success || details.data is! Map) {
        HelperMethods.printDebug(
          '[Session] ${server.name} did not say who we are: ${details.error}',
        );
        return (token: null, details: null, error: details.error);
      }
      return (
        token: token,
        details: ServerDetails.fromJson(details.data as Map<String, dynamic>),
        error: null,
      );
    } catch (e) {
      HelperMethods.printDebug('[Session] login error: $e');
      return (token: null, details: null, error: e.toString());
    }
  }

  /// Silent SIWS re-login for any joined server, not only the selected one —
  /// the notifications cubit keeps every subscribed server's token fresh so
  /// its Realtime subscription doesn't lapse. The key comes from the seed, so
  /// it never prompts. The new token is announced on [logins] and returned;
  /// null when it did not work.
  Future<String?> reAuthenticate(String serverId) {
    final existing = _refreshing[serverId];
    if (existing != null) return existing;
    if (_retries.holdsBack(serverId)) return Future.value(null);
    final future = _reAuthenticate(serverId);
    _refreshing[serverId] = future;
    future.whenComplete(() => _refreshing.remove(serverId));
    return future;
  }

  Future<String?> _reAuthenticate(String serverId) async {
    final server = serverById(serverId);
    if (server == null) return null;

    final result = await login(server);
    if (result.error == ServerDb.serverGone) _gone.add(serverId);
    final token = result.token;
    final details = result.details;
    if (token == null || details == null) return null;

    // This runs on a timer rather than on anything the user did, so it is the
    // path most likely to be the one carrying a change an operator made an
    // hour ago. The whole reply goes on, not just the token.
    _logins.add((serverId: serverId, token: token, details: details));
    return token;
  }

  // ── Calls ─────────────────────────────────────────────────

  /// Whether [response] says the session token is invalid or expired. Checks
  /// the structured error code first, then falls back to the words older
  /// servers send instead.
  static bool _isSessionInvalid(APIResponse response) =>
      !response.success &&
      (ErrorCode.isSessionInvalid(response.errorCode) ||
          // Legacy fallback — remove once all deployments send codes.
          (response.error != null &&
              (response.error!.contains('expired') ||
                  response.error!.contains('Invalid token') ||
                  response.error!.contains('No token found') ||
                  response.error!.contains('Token is not linked'))));

  /// Run [call] with [server]'s bearer token. A token near expiry starts a
  /// refresh alongside it; a call refused for its session signs in again and
  /// is tried once more.
  ///
  /// Takes the server rather than reading the selection, which is what lets
  /// a call act on a server you are not looking at.
  Future<APIResponse> callFor(
    Server server,
    Future<APIResponse> Function(String token) call,
  ) async {
    if (server.isTokenNearExpiry) {
      // Proactive; coalesced by reAuthenticate.
      unawaited(reAuthenticate(server.id));
    }

    var response = await call(server.token);
    clocks.heard(server.id, response.serverTime);

    if (_isSessionInvalid(response)) {
      final newToken = await reAuthenticate(server.id);
      if (newToken != null) response = await call(newToken);
    }
    return response;
  }

  /// [server]'s token for a transfer that outlasts a single call: read from
  /// the list each time it is asked, so a background refresh reaches a big
  /// upload partway through, and signed in again when asked to `refresh`.
  BearerToken bearerFor(Server server) => ({bool refresh = false}) async {
    final current = serverById(server.id) ?? server;
    if (refresh || current.isTokenNearExpiry) {
      final fresh = await reAuthenticate(server.id);
      if (fresh != null) return fresh;
    }
    return current.token;
  };

  // ── Who we have met ─────────────────────────────────────

  /// Everybody this client has met on its servers. Here because it has to
  /// outlive every page and be shared by every `MembersApi`, which holds
  /// nothing.
  final MemberCache members = MemberCache();

  /// How far each server's clock is from this device's, from the answers
  /// [callFor] and [signIn] get: what signed claims are dated by.
  final ServerClocks clocks = ServerClocks();

  // ── Where to hold a call ────────────────────────────────

  /// Which of a server's LiveKit regions this device is nearest to, and how
  /// busy each was. One for the session, so a measurement is cached across
  /// joins rather than taken again by every `VoiceApi`, which holds nothing.
  final VoiceRegionProbe regionProbe = VoiceRegionProbe();

  // ── After a write ───────────────────────────────────────

  final _details = StreamController<SessionDetails>.broadcast(sync: true);

  /// Every re-read of a server's details that [refreshDetails] made.
  /// `ServerCubit` lands each one, as it lands a re-login's.
  Stream<SessionDetails> get details => _details.stream;

  /// Read [server]'s details again and announce them on [details].
  ///
  /// For a write that moves something the server list holds — a role change
  /// moves the caller's own permission bits, a DM setting is a field on their
  /// own row. The stream is synchronous, so the list already holds the new
  /// row when this answers. A failed read announces nothing; the server's own
  /// doorbell refreshes it later, and that path is the one that notices a
  /// server deleted out from under.
  Future<bool> refreshDetails(Server server) async {
    final response = await callFor(
      server,
      (token) => _servers.getServerDetails(
        server.supabaseUrl,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
      ),
    );
    if (!response.success || response.data is! Map) return false;
    _details.add((
      serverId: server.id,
      details: ServerDetails.fromJson(response.data as Map<String, dynamic>),
    ));
    return true;
  }

  Future<void> dispose() async {
    _retriesMade?.dispose();
    await _gone.close();
    await realtime.dispose();
    await _changes.close();
    await _callChanges.close();
    await _logins.close();
    await _details.close();
  }
}
