import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:supabase/supabase.dart';

import '../../data/classes/server.dart';
import 'claim_signer.dart';
import 'here_outbox.dart';
import 'here_trust.dart';
import 'server_realtime.dart';
import 'voice_locations.dart';

/// Over the helper budget and one job: one server's voice-channel map over
/// broadcast.
///
/// The live "who is in which voice channel" map for one server, over Realtime
/// broadcast.
///
/// One message per channel change, in either direction. Broadcast has no
/// per-client window the way presence does, which is the entire reason this
/// isn't part of the presence payload — see [VoiceLocations] for the split and
/// why presence still has a job.
///
/// Broadcast is also stateless: it carries changes, never the current picture.
/// So on subscribe we fetch a snapshot from LiveKit ([fetchRoster]) and say
/// again where we are, because a client that has just connected has missed
/// every change so far and everyone else has missed ours.
///
/// Who has a screen up rides the same messages ([sharing]): it changes about
/// as often as a location does, and only ever for somebody in a call.
class VoiceBroadcast {
  /// The local user, whose location we're the only one who can report.
  final String userId;

  /// The authoritative roster, `{userId: channelId}`, and who is sharing a
  /// screen (null from a server that does not say), or null if it can't be
  /// fetched right now — a failed snapshot is survivable, we just start from
  /// what the deltas tell us.
  final Future<VoiceRosterRead?> Function() fetchRoster;

  /// [locations] moved.
  final void Function() onChanged;

  RealtimeLease? _topic;
  late final HereOutbox _outbox;
  late final HereInbox _inbox;
  Map<String, String> _locations;
  Set<String> _sharing;

  /// Each sharer's sealed description of what their share shows (#24), as
  /// their own `here` said it. Opened by `ShareAboutCubit`, never here.
  Map<String, String> _abouts;
  bool _subscribed = false;

  /// Where we last told everyone we are. Held separately from the map because
  /// broadcast doesn't echo to the sender, so our own entry never arrives — and
  /// "we've said nothing yet" is not the same as "we said we're nowhere".
  String? _announced;
  bool _announcedSharing = false;
  String? _announcedAbout;
  bool _hasAnnounced = false;

  /// When each person's own broadcast last reached us, on [_clock]. Whoever
  /// spoke shortly before a read, or while it was out, outranks it; see
  /// [VoiceLocations.heardSince].
  final Map<String, Duration> _heardAt = {};
  final Stopwatch _clock = Stopwatch()..start();
  int _epoch = 0;
  bool _disposed = false;

  /// Whether a roster read has answered, or failed, since this was built.
  /// Until then an empty channel may only be one we have not heard about.
  bool get rosterRead => _rosterRead;
  bool _rosterRead = false;

  /// The one second look at the roster — see [recheckAfter].
  Timer? _recheck;

  /// When the read made as this was built went out, on [_clock].
  Duration? _firstReadAt;

  /// How soon after that read a first join may count on it, rather than
  /// reading again. A move inside the gap is caught by the look
  /// [recheckAfter] later; each read is `voice_roster`, an edge function
  /// asking the database and LiveKit, and one join used to ask it twice
  /// within milliseconds and keep only the second answer.
  static const firstReadServesJoinWithin = Duration(seconds: 1);

  /// A look asked for by [recheckSoon], pending.
  Timer? _soon;

  /// How long after joining to ask LiveKit again.
  ///
  /// A killed app stays in LiveKit's room until its departure timeout, about
  /// twenty seconds, and a roster read inside that window lists a session
  /// that is already dead. Nothing that session says afterwards can correct
  /// it — it says nothing — so a client that joined in that window drew the
  /// ghost until its next reconnect. One more read, after the window, does.
  static const recheckAfter = Duration(seconds: 30);

  /// How long [recheckSoon] waits: long enough for LiveKit to have let the
  /// departed go, so the read does not put them straight back.
  static const recheckSoonAfter = Duration(seconds: 3);

  /// [initial] carries the last known map through a reconnect, so the channel
  /// list doesn't blink empty while the replacement snapshot is in flight,
  /// and [memory] what was taken from whom, so the rebuild lets nothing in
  /// that the last one would have refused.
  VoiceBroadcast({
    required ServerRealtime realtime,
    required Server server,
    required this.userId,
    required this.fetchRoster,
    required this.onChanged,
    Map<String, String> initial = const {},
    Set<String> initialSharing = const {},
    Map<String, String> initialAbouts = const {},
    ClaimSigner? signer,
    Map<String, String> keys = const {},
    HereMemory? memory,
  }) : _locations = initial,
       _sharing = initialSharing,
       _abouts = initialAbouts {
    int nowMs() => signer?.nowMs() ?? DateTime.now().millisecondsSinceEpoch;
    _outbox = HereOutbox(
      serverId: server.id,
      userId: userId,
      nowMs: nowMs,
      ready: signer?.ready,
      sign: (payload) async => signer?.sign(payload),
      // Not stopped by [dispose]: the "nowhere" said on the way out is
      // signed after it starts, and [dispose] waits for it.
      send: (message) {
        if (!_subscribed) return;
        _topic?.send(VoiceLocations.event, message);
      },
    );
    _inbox = HereInbox(
      serverId: server.id,
      // With nothing to check against, nothing signed is believed.
      verify:
          signer?.verify ??
          ({
            required String payload,
            required String signature,
            required String publicKey,
          }) async => false,
      nowMs: nowMs,
      onTake: _apply,
      memory: memory,
    );
    unawaited(_inbox.setKeys(keys));
    _topic = realtime.join(
      server,
      VoiceLocations.topic(server.id),
      onStatus: (status) {
        if (status != RealtimeSubscribeStatus.subscribed || _disposed) return;
        _subscribed = true;
        // Everyone else kept our last delta while we were away, but it may be
        // stale — and if we joined a channel with the topic down, they never
        // heard it at all. That holds on the very first join too: an app that
        // was killed mid-call never said it left, and everyone else still
        // draws it in that call once its new session comes online. One
        // "nowhere" per start is what clears that ghost.
        if (_hasAnnounced) _send();
        final firstReadAt = _firstReadAt;
        _firstReadAt = null;
        final justRead =
            firstReadAt != null &&
            _clock.elapsed - firstReadAt < firstReadServesJoinWithin;
        if (!justRead) unawaited(_snapshot());
        _recheck ??= Timer(recheckAfter, () {
          if (!_disposed) unawaited(_snapshot());
        });
      },
    )?..onBroadcast(VoiceLocations.event, _onDelta);
    // Read now as well, not only once the topic is joined. The read is an
    // ordinary request, and a server answers a socket's joins one at a time,
    // so the voice topic can be seconds behind the others; the sidebar had
    // no calls to draw until it was. The read after the join still comes,
    // for whatever moved before the deltas could reach us, unless the join
    // came so soon after this one that it would read the same thing
    // ([firstReadServesJoinWithin]). A topic already joined has answered
    // from inside `join`, and read there.
    if (_topic != null && !_subscribed) {
      _firstReadAt = _clock.elapsed;
      unawaited(_snapshot());
    }
  }

  /// Read the roster again shortly: someone left our call and never said so
  /// (`VoiceLocations.leftSilently`). Several departures in a row share one
  /// read.
  void recheckSoon() {
    if (_disposed || _soon != null) return;
    _soon = Timer(recheckSoonAfter, () {
      _soon = null;
      if (!_disposed) unawaited(_snapshot());
    });
  }

  /// Where each member is, the local user included if they've been heard about.
  Map<String, String> get locations => _locations;

  /// Who has a screen up, by user id.
  Set<String> get sharing => _sharing;

  /// Each sharer's sealed share description, by user id.
  Map<String, String> get abouts => _abouts;

  /// Where we last told everyone we are, null for nowhere or nothing yet.
  String? get announced => _announced;

  /// Tell everyone we're now in [channelId], or nowhere when it's null, and
  /// whether we have a screen up there, and what it shows ([about], sealed).
  ///
  /// Repeating ourselves is dropped: LiveKit emits state far more often than it
  /// changes rooms, and every one of those would otherwise be a message to the
  /// whole server. [again] says it anyway, for a place everyone may have
  /// stopped believing: we have just come back into a room we never left.
  void announce(
    String? channelId, {
    bool sharing = false,
    String? about,
    bool again = false,
  }) {
    sharing = sharing && channelId != null;
    if (!sharing) about = null;
    if (!again &&
        _hasAnnounced &&
        channelId == _announced &&
        sharing == _announcedSharing &&
        about == _announcedAbout) {
      return;
    }
    _announced = channelId;
    _announcedSharing = sharing;
    _announcedAbout = about;
    _hasAnnounced = true;
    _send();
  }

  void _send() {
    // Before the join, `sendBroadcastMessage` silently falls back to an HTTP
    // POST. It would work, but the subscribe callback is a few milliseconds
    // away and re-sends this anyway.
    if (!_subscribed) return;
    // Signed, in order, each later than the last (`HereOutbox`).
    _outbox.say(
      channelId: _announced,
      sharing: _announcedSharing,
      about: _announcedAbout,
    );
  }

  /// Everybody's sign-in key, from the member list: what a `here` is checked
  /// against. One that was waiting for its sender's key is judged again.
  set keys(Map<String, String> keys) => unawaited(_inbox.setKeys(keys));

  void _onDelta(Map<String, dynamic> message) {
    if (_disposed) return;
    final delta = VoiceLocations.decode(message);
    if (delta == null) return;
    // Believed only with its sender's signature (`HereTrust`).
    unawaited(_inbox.receive(delta));
  }

  /// A `here` the inbox took. [withAbout] is false for an unsigned one, whose
  /// share description nothing vouches for.
  void _apply(HereDelta delta, {required bool withAbout}) {
    if (_disposed) return;
    _heardAt[delta.userId] = _clock.elapsed;
    _locations = VoiceLocations.applyDelta(
      _locations,
      userId: delta.userId,
      channelId: delta.channelId,
    );
    _sharing = VoiceLocations.applySharing(
      _sharing,
      userId: delta.userId,
      channelId: delta.channelId,
      sharing: delta.sharing,
    );
    _abouts = VoiceLocations.applyAbout(
      _abouts,
      userId: delta.userId,
      channelId: delta.channelId,
      sharing: delta.sharing,
      about: withAbout ? delta.about : null,
    );
    onChanged();
  }

  Future<void> _snapshot() async {
    final epoch = ++_epoch;
    final asked = _clock.elapsed;
    final roster = await fetchRoster();
    // A newer snapshot started while this one was out, or we were torn down.
    if (_disposed || epoch != _epoch) return;
    if (roster == null) {
      // Nothing more to wait for: the deltas are all there will be.
      if (!_rosterRead) {
        _rosterRead = true;
        onChanged();
      }
      return;
    }
    _rosterRead = true;
    final heard = VoiceLocations.heardSince(_heardAt, asked: asked);
    // Nobody older can outrank this read or any later one.
    _heardAt.removeWhere((userId, _) => !heard.contains(userId));
    _locations = VoiceLocations.mergeSnapshot(
      roster.locations,
      current: _locations,
      heard: heard,
    );
    _sharing = VoiceLocations.mergeSharing(
      roster.sharing,
      current: _sharing,
      heard: heard,
      locations: _locations,
    );
    // What each share shows, from the read for whoever has not spoken
    // since; a share the read no longer finds takes it along.
    final abouts = VoiceLocations.mergeAbouts(
      roster.abouts,
      current: _abouts,
      heard: heard,
      sharing: _sharing,
    );
    if (!mapEquals(abouts, _abouts)) _abouts = abouts;
    onChanged();
  }

  Future<void> dispose() async {
    _disposed = true;
    _recheck?.cancel();
    _soon?.cancel();
    // What was said last — "nowhere", when the server's context closes — is
    // still being signed; let it go before the topic does.
    await _outbox.idle.timeout(const Duration(seconds: 2), onTimeout: () {});
    final topic = _topic;
    _topic = null;
    await topic?.release();
  }
}
