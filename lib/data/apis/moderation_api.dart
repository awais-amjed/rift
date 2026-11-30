import '../classes/api_response.dart';
import '../enums/dm_policy.dart';
import '../enums/member_report_reason.dart';
import '../enums/report_outcome.dart';
import '../repositories/server_repository.dart';
import '../repositories/server_session.dart';
import '../repositories/session_repository.dart';

/// Acting on a person: server mutes, bans and kicks, time-outs, reports, and
/// the DM gate — blocks, who may start a DM, and the requests it holds back.
///
/// Pass-throughs: the reports page, the members page and the DM cubit hold
/// the state. The one exception is [setDmPolicy], which is our own row, and
/// re-reads the server so the list holds the new setting when it answers.
///
/// Holds nothing, so a widget builds one from the session.
class ModerationApi {
  final ServerSession _target;

  ModerationApi(this._target);

  SessionRepository get _session => _target.session;

  ServerRepository get _repository => _session.repository;

  // ── Server-wide mutes, bans and kicks ─────────────────────

  /// Persistently mutes/deafens/bans a user server-wide (requires channel
  /// manager or server admin).
  ///
  /// Omitted flags are left as they are — the endpoint reads the row back and
  /// reports the whole state, so a caller changing one thing never has to know
  /// the others.
  ///
  /// A ban is the persistent end of moderation: it removes them from every
  /// live call immediately and RLS refuses them everything afterwards. Setting
  /// [isBanned] false lets them back in; nothing else about them changed while
  /// they were out.
  Future<APIResponse> moderateUser({
    required String userId,
    bool? isMuted,
    bool? isDeafened,
    bool? isBanned,
  }) async => _peerRefusal(
    await _target.call(
      (server, token) => _repository.moderateUser(
        server.supabaseUrl,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
        userId: userId,
        isMuted: isMuted,
        isDeafened: isDeafened,
        isBanned: isBanned,
      ),
    ),
  );

  /// Removes somebody until they come back through a new invite.
  ///
  /// A ban the next invite lifts (`kick_member`): out of every call now, and
  /// back as a newcomer — their roles and private-channel seats are gone,
  /// their name and messages are not. `KICK_MEMBERS`, checked by the server.
  Future<APIResponse> kickMember({required String userId}) async =>
      _peerRefusal(
        await _target.call(
          (server, token) => _repository.moderateUser(
            server.supabaseUrl,
            anonKey: server.supabaseKey ?? '',
            bearerToken: token,
            userId: userId,
            kick: true,
          ),
        ),
      );

  /// A kick or ban refused because they could do the same to you, said as
  /// what to do about it. The server only says that they cannot be removed,
  /// and even the owner read that as a dead end, when taking their role away
  /// first is all it needs. Matched on the server's words, the code being the
  /// same for every refusal of permission; anything else is passed through.
  static APIResponse _peerRefusal(APIResponse response) {
    final error = response.error ?? '';
    final String? said;
    if (error.contains('can kick or ban cannot be kicked')) {
      said =
          'They have a role that can kick or ban. Take that role away '
          'first, then kick them.';
    } else if (error.contains('can ban cannot be banned')) {
      said =
          'They have a role that can ban. Take that role away first, then '
          'ban them.';
    } else {
      return response;
    }
    return APIResponse(
      success: false,
      data: response.data,
      error: said,
      errorCode: response.errorCode,
      serverTime: response.serverTime,
    );
  }

  // ── Time-outs ─────────────────────────────────────────────

  /// Time [targetId] out for [duration]; [Duration.zero] lifts it.
  Future<APIResponse> timeOutMember({
    required String targetId,
    required Duration duration,
  }) => _target.call(
    (server, token) => _repository.timeOutMember(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      targetId: targetId,
      minutes: duration.inMinutes,
    ),
  );

  // ── Reports ───────────────────────────────────────────────

  Future<APIResponse> reportMessage({
    required int messageId,
    required MemberReportReason reason,
    String? note,
  }) => _target.call(
    (server, token) => _repository.reportMessage(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      messageId: messageId,
      reason: reason.toJson(),
      note: note,
    ),
  );

  Future<APIResponse> reportMember({
    required String targetId,
    required MemberReportReason reason,
    String? note,
  }) => _target.call(
    (server, token) => _repository.reportMember(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      targetId: targetId,
      reason: reason.toJson(),
      note: note,
    ),
  );

  /// Open reports, or the closed ones kept for 90 days.
  Future<APIResponse> listReports({required bool open}) => _target.call(
    (server, token) => _repository.listReports(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      open: open,
    ),
  );

  Future<APIResponse> resolveReport({
    required int reportId,
    required ReportOutcome outcome,
  }) => _target.call(
    (server, token) => _repository.resolveReport(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      reportId: reportId,
      outcome: outcome.toJson(),
    ),
  );

  // ── Blocks ────────────────────────────────────────────────

  Future<APIResponse> listBlocks() => _target.call(
    (server, token) => _repository.listBlocks(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
    ),
  );

  Future<APIResponse> setBlocked({
    required String peerId,
    required bool blocked,
  }) => _target.call(
    (server, token) => _repository.setBlocked(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      userId: server.user?.id ?? '',
      peerId: peerId,
      blocked: blocked,
    ),
  );

  // ── Who may start a DM ────────────────────────────────────

  /// Our own row, so the server is read again once it is saved: the setting
  /// lives on the server list's copy of us, which the dialog draws from.
  Future<APIResponse> setDmPolicy(DmPolicy policy) async {
    final server = _target.server;
    final user = server?.user;
    if (server == null || user == null) {
      return APIResponse.error(ServerSession.gone);
    }
    final response = await _session.callFor(
      server,
      (token) => _repository.setDmPolicy(
        server.supabaseUrl,
        anonKey: server.supabaseKey ?? '',
        bearerToken: token,
        userId: user.id,
        policy: policy.toJson(),
      ),
    );
    if (response.success) await _session.refreshDetails(server);
    return response;
  }

  Future<APIResponse> dmLinkState({required String peerId}) => _target.call(
    (server, token) => _repository.dmLinkState(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      peerId: peerId,
    ),
  );

  /// The DM list's first page, the requests and the blocks in one call;
  /// `PGRST202` from a server without it.
  Future<APIResponse> dmLists() => _target.call(
    (server, token) => _repository.dmLists(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
    ),
  );

  Future<APIResponse> dmRequests() => _target.call(
    (server, token) => _repository.dmRequests(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
    ),
  );

  Future<APIResponse> answerDmRequest({
    required String peerId,
    required bool accept,
  }) => _target.call(
    (server, token) => _repository.answerDmRequest(
      server.supabaseUrl,
      anonKey: server.supabaseKey ?? '',
      bearerToken: token,
      peerId: peerId,
      accept: accept,
    ),
  );
}
