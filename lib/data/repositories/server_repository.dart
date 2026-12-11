import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show parseHttpDate;
import 'package:supabase/supabase.dart' hide ErrorCode;

import '../../logic/services/chat_message_ops.dart';
import '../../logic/services/paging.dart';
import '../../logic/services/reaction_ops.dart';
import '../classes/api_response.dart';
import '../classes/member_page.dart';
import '../classes/resolved_invite.dart' show needsAccountIn;
import '../classes/sealed_keys.dart';
import '../classes/server_limits.dart';
import '../device_id.dart';
import '../enums/error_code.dart';
import 'channel_update_patch.dart';
import 'server_db.dart';
import 'server_pass_repository.dart' show joinAddress;
import 'server_start_share.dart';
import 'server_user_row.dart';

part 'server_repository_auth.dart';
part 'server_repository_bots.dart';
part 'server_repository_channel_keys.dart';
part 'server_repository_channels.dart';
part 'server_repository_chat.dart';
part 'server_repository_chat_reads.dart';
part 'server_repository_dm_calls.dart';
part 'server_repository_dm_requests.dart';
part 'server_repository_invites.dart';
part 'server_repository_members.dart';
part 'server_repository_moderation.dart';
part 'server_repository_ownership.dart';
part 'server_repository_pins.dart';
part 'server_repository_polls.dart';
part 'server_repository_push.dart';
part 'server_repository_reactions.dart';
part 'server_repository_roles.dart';
part 'server_repository_search.dart';
part 'server_repository_server.dart';
part 'server_repository_soundboard.dart';
part 'server_repository_unread.dart';
part 'server_repository_voice.dart';
part 'server_repository_voice_regions.dart';
part 'server_repository_webhooks.dart';

/// All I/O against a self-hosted server.
///
/// Two transports, and which one a call uses is not arbitrary. Almost
/// everything is a **direct PostgREST call** under the row-level security
/// policies — reading messages, sending one, editing your own, member lists,
/// channels, invites, read cursors. What remains an **edge function** is only
/// what genuinely can't be a table call:
///
///   * it needs a secret the client must never hold — `get_channel_token`
///     (LiveKit API secret), `create_server`, `login` for the first join, when
///     there is no anon key yet (after that a sign-in goes straight to
///     GoTrue: [login]);
///   * it runs before the caller is a member, or before they have a key at all
///     — `resolve_invite`, `register`;
///   * the channel keys, for servers older than the database calls that
///     replaced them: reading since self-host 063 (`my_channel_key`,
///     `my_key_work` for `get_channel_key`, `sweep_channel_keys`), storing
///     since 077 (`store_channel_keys`, `store_key_work` for
///     `post_channel_keys`).
///
/// Everything else was an endpoint that existed only because clients weren't
/// trusted with the database — which was never a decision, just a consequence
/// of tables without policies.
class ServerRepository
    with
        _AuthApiMixin,
        _BotApiMixin,
        _ChannelApiMixin,
        _ChatApiMixin,
        _ChannelKeysApiMixin,
        _ChatReadApiMixin,
        _SearchChangesApiMixin,
        _DmCallsApiMixin,
        _DmRequestsApiMixin,
        _InviteListApiMixin,
        _MemberApiMixin,
        _ModerationApiMixin,
        _PushApiMixin,
        _ReactionApiMixin,
        _RoleApiMixin,
        _OwnershipApiMixin,
        _PinApiMixin,
        _PollApiMixin,
        _ServerApiMixin,
        _SoundboardApiMixin,
        _UnreadApiMixin,
        _VoiceApiMixin,
        _VoiceRegionsMixin,
        _WebhookApiMixin {
  /// The most of a list `listReports` reads at once.
  static const reportsPage = 50;

  /// The most links `listInvites` reads at once.
  static const invitesPage = 200;

  /// [client] and [askAgainAfter] are for a test; the app posts with
  /// `http.post`, a connection per call, as it always has, and asks the
  /// database through clients of its own.
  ServerRepository({
    http.Client? client,
    this.askAgainAfter = const Duration(seconds: 2),
  }) : _send = client?.post ?? http.post,
       _db = ServerDb(httpClient: client) {
    _start = ServerStartShare(_db);
  }

  final Future<http.Response> Function(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  })
  _send;

  @override
  final ServerDb _db;

  /// An app's first loads on a server, asked once (`server_start`).
  @override
  late final ServerStartShare _start;

  /// The chat key each server's details said we hold there, this run, by
  /// `'<url>|<user id>'`. Publishing a key the server already holds then asks
  /// nothing ([publishChatKey]).
  @override
  final Map<String, String> _chatKeysHeard = {};

  /// What comes back when the functions' runtime is not there to answer. The
  /// functions themselves always answer 200, so none of these is a function's
  /// answer, and none carries the envelope. Seen on the local stack Oct 20
  /// 2026: Kong answers 500 while the runtime's container is stopped (its name
  /// no longer resolves) and 502 in the moment it comes back; the runtime's
  /// own router answers 500 when a worker cannot start or dies mid-call. 503
  /// and 504 are a proxy in front with nobody behind it, or one that gave up
  /// waiting.
  static const _gatewayTrouble = {500, 502, 503, 504};

  /// The statuses asked once more, [askAgainAfter] later. Not 504: the
  /// function may still be running, and it could write twice.
  static const _askAgain = {500, 502, 503};

  /// How long the second try waits. When the runtime dies — as it did on the
  /// first voice join after a quiet spell, Oct 19 2026, out of memory — Docker
  /// starts it again, and on the local stack Kong answered 502 then 503 for
  /// about 1.4 s after (measured Oct 20 2026), with a lone 503 now and then
  /// for a few seconds more. A second try one second on still landed in it.
  final Duration askAgainAfter;

  /// POST to an edge function and normalise its envelope.
  ///
  /// Every part uses it, which is why it is here — the class is the meeting
  /// point for what several mixins share. It is also the only place that knows
  /// the difference between "this server is down" and "this call failed", and
  /// the UI shows very different things for the two.
  @override
  Future<APIResponse> _post(
    String supabaseUrl,
    String functionName,
    Map<String, dynamic> body, {
    String? bearerToken,
  }) async {
    try {
      final uri = Uri.parse('$supabaseUrl/functions/v1/$functionName');
      Future<http.Response> send() => _send(
        uri,
        headers: {
          'Content-Type': 'application/json',
          if (bearerToken != null) 'Authorization': 'Bearer $bearerToken',
        },
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 15));
      var response = await send();
      if (_isMissingFunction(response)) return _missingFunction(response);
      if (_askAgain.contains(response.statusCode)) {
        APIResponse.log?.call(
          '$functionName: the gateway answered ${response.statusCode}; '
          'asking again',
        );
        await Future<void>.delayed(askAgainAfter);
        response = await send();
        if (_isMissingFunction(response)) return _missingFunction(response);
      }
      if (_gatewayTrouble.contains(response.statusCode)) {
        return APIResponse.error(
          'This server is having trouble right now. Try again in a moment.',
          errorCode: ErrorCode.serverTimeout,
        );
      }
      final result = jsonDecode(response.body) as Map<String, dynamic>;
      return _fromSupabaseCF(result, serverTime: _serverTime(response));
    } on TimeoutException {
      return APIResponse.error(
        "This server isn't responding — it may be offline. Try again later.",
        errorCode: ErrorCode.serverTimeout,
      );
    } catch (e) {
      // Distinguish "can't reach the server" from other failures so the UI can
      // show a friendly offline message instead of a raw exception.
      final msg = e.toString().toLowerCase();
      final isConnectionError =
          e is http.ClientException ||
          msg.contains('socketexception') ||
          msg.contains('failed host lookup') ||
          msg.contains('connection refused') ||
          msg.contains('connection closed') ||
          msg.contains('network is unreachable');
      if (isConnectionError) {
        return APIResponse.error(
          "Can't reach this server. It may be offline, or check your connection.",
          errorCode: ErrorCode.serverUnreachable,
        );
      }
      return APIResponse.error(e);
    }
  }

  /// GoTrue's web3 grant, asked directly ([login]), or null where the `login`
  /// function should be asked instead: the gateway refused the key (401) or
  /// has no such route (404).
  ///
  /// Answers as the function did: the session on success, and on a refusal
  /// GoTrue's own words with `signature_invalid`, since the clock check
  /// (`isClockRefusal`) reads those words, with the server's time beside them.
  @override
  Future<APIResponse?> _web3Grant(
    String supabaseUrl, {
    required String anonKey,
    required String message,
    required String signature,
  }) async {
    try {
      final response = await _send(
        Uri.parse('$supabaseUrl/auth/v1/token?grant_type=web3'),
        headers: {'Content-Type': 'application/json', 'apikey': anonKey},
        body: jsonEncode({
          'chain': 'solana',
          'message': message,
          'signature': signature,
        }),
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 401 || response.statusCode == 404) {
        return null;
      }
      if (_gatewayTrouble.contains(response.statusCode)) {
        return APIResponse.error(
          'This server is having trouble right now. Try again in a moment.',
          errorCode: ErrorCode.serverTimeout,
        );
      }
      final body = jsonDecode(response.body);
      final data = body is Map<String, dynamic> ? body : <String, dynamic>{};
      if (response.statusCode == 200) {
        return APIResponse(
          success: true,
          data: data,
          serverTime: _serverTime(response),
        );
      }
      return APIResponse(
        success: false,
        error:
            (data['error_description'] ?? data['msg'] ?? 'Login failed')
                as String,
        errorCode: ErrorCode.signatureInvalid,
        serverTime: _serverTime(response),
      );
    } on TimeoutException {
      return APIResponse.error(
        "This server isn't responding — it may be offline. Try again later.",
        errorCode: ErrorCode.serverTimeout,
      );
    } on FormatException {
      return null;
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (e is http.ClientException ||
          msg.contains('socketexception') ||
          msg.contains('failed host lookup') ||
          msg.contains('connection refused') ||
          msg.contains('connection closed') ||
          msg.contains('network is unreachable')) {
        return APIResponse.error(
          "Can't reach this server. It may be offline, or check your connection.",
          errorCode: ErrorCode.serverUnreachable,
        );
      }
      return APIResponse.error(e);
    }
  }

  APIResponse _fromSupabaseCF(
    Map<String, dynamic> data, {
    DateTime? serverTime,
  }) {
    if (data['success'] == true) {
      return APIResponse(
        success: true,
        data: data['data'],
        serverTime: serverTime,
      );
    }
    return APIResponse(
      success: false,
      error: data['error'] as String? ?? 'Unknown error',
      errorCode: data['code'] as String?,
      serverTime: serverTime,
    );
  }

  /// The edge runtime's own answer for a function this server does not have
  /// — an older server, before the function came in: a 500 whose body is not
  /// the `{success, data, error, code}` envelope. It is read before the 500
  /// counts as trouble, or the caller's fallback to the older call never ran,
  /// and before a second try, which could not find it either.
  static bool _isMissingFunction(http.Response response) {
    if (response.statusCode != 500) return false;
    try {
      final body = jsonDecode(response.body);
      final message = body is Map<String, dynamic> ? body['msg'] : null;
      return message is String &&
          !body.containsKey('success') &&
          message.contains('could not find an appropriate entrypoint');
    } on FormatException {
      return false;
    }
  }

  static APIResponse _missingFunction(http.Response response) => APIResponse(
    success: false,
    error: 'This server needs an update for that',
    errorCode: ErrorCode.functionMissing,
    serverTime: _serverTime(response),
  );

  static DateTime? _serverTime(http.Response response) {
    final date = response.headers['date'];
    if (date == null) return null;
    try {
      return parseHttpDate(date);
    } on FormatException {
      return null;
    }
  }
}
