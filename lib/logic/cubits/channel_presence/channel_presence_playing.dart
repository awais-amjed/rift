part of 'channel_presence_cubit.dart';

/// The game in our presence entry, and the games in everybody else's (#25),
/// each shown only with its player's signature (signed presence,
/// `WIRE.md` §9).
mixin _PlayingMixin on Cubit<ChannelPresenceState> {
  ClaimSigner? get _signer;
  String get _serverId;
  Server? get _server;
  bool get _publishing;
  set _tracked(bool value);
  void _ensureTracked();
  void _emit();
  VoiceBroadcast? get _voice;

  /// What ours should say: the game while the setting is on. Fed by
  /// [watchPlaying].
  String? _playing;
  StreamSubscription<String?>? _playingSub;

  /// Our last signature over [_playing], reused until the game changes or it
  /// is [SignedGame.resignAfter] old.
  ({String game, int at, String sig})? _signedGame;

  /// What each entry says its member is playing, where its player signed it,
  /// kept as the same map while nobody's changes, so a reader selecting it
  /// redraws only for a change.
  Map<String, String> _playingById = const {};

  /// Everybody's sign-in key, from the member list: what their game and
  /// their `here`s are checked against. Fed by [watchKeys].
  Map<String, String> _keys = const {};
  StreamSubscription<Map<String, String>>? _keysSub;

  /// The entries presence last gave us, read again when a key lands or a
  /// signature ages out. Never a fresh look at presence: one taken before it
  /// has answered finds nobody, and would draw everybody offline.
  List<Map<String, dynamic>> _lastPayloads = const [];

  /// Bumped by every read, so a slow check finishing late cannot overwrite
  /// the answer to a newer sync.
  int _playingRead = 0;

  /// Re-checks once an hour: a signature ages out with no presence event to
  /// say so, and ours is made again before it does.
  Timer? _playingClock;

  /// Puts [playing]'s game in our presence entry, starting from [initial].
  ///
  /// A change is published again, within the ration, like the entry itself.
  /// One sent while a publish is still out waits for its answer
  /// ([_publishPending] looks again then), since a second one queued behind
  /// it would never go.
  void watchPlaying(Stream<String?> playing, {String? initial}) {
    _playing = initial;
    unawaited(_playingSub?.cancel());
    _playingSub = playing.listen((game) {
      if (game == _playing) return;
      _playing = game;
      if (_publishing) return;
      _tracked = false;
      _ensureTracked();
    });
    _playingClock ??= Timer.periodic(const Duration(hours: 1), (_) {
      unawaited(_readPlaying(_lastPayloads));
      final signed = _signedGame;
      final signer = _signer;
      if (_playing != null &&
          signed != null &&
          signer != null &&
          !SignedGame.reusable(signed.at, signer.nowMs()) &&
          !_publishing) {
        _tracked = false;
        _ensureTracked();
      }
    });
  }

  /// Takes everybody's sign-in keys from [keys] (the member list's), starting
  /// from [initial]. A key arriving may let a game already in presence show.
  void watchKeys(
    Stream<Map<String, String>> keys, {
    required Map<String, String> initial,
  }) {
    _keys = initial;
    unawaited(_keysSub?.cancel());
    _keysSub = keys.listen((next) {
      if (identical(next, _keys)) return;
      _keys = next;
      _voice?.keys = next;
      unawaited(_readPlaying(_lastPayloads));
    });
  }

  /// Our game as the entry will carry it: signed, or nothing at all when it
  /// cannot be, since an unsigned game is shown to nobody.
  Future<({String game, int at, String sig})?> _signedPlaying() async {
    final game = _playing;
    final signer = _signer;
    final userId = _server?.user?.id;
    if (game == null || signer == null || userId == null) return null;
    await signer.ready();
    final last = _signedGame;
    final now = signer.nowMs();
    if (last != null &&
        last.game == game &&
        SignedGame.reusable(last.at, now)) {
      return last;
    }
    final sig = await signer.sign(
      ClaimSignature.playing(
        serverId: _serverId,
        userId: userId,
        at: now,
        game: game,
      ),
    );
    if (sig == null) return null;
    return _signedGame = (game: game, at: now, sig: sig);
  }

  /// Works out who is playing what from the entries in [payloads].
  Future<void> _readPlaying(List<Map<String, dynamic>> payloads) async {
    _lastPayloads = payloads;
    final signer = _signer;
    final read = ++_playingRead;
    final playing = signer == null
        ? const <String, String>{}
        : await SignedGame.read(
            payloads,
            serverId: _serverId,
            keys: _keys,
            nowMs: signer.nowMs(),
            verify: signer.verify,
          );
    if (isClosed || read != _playingRead) return;
    if (mapEquals(playing, _playingById)) return;
    _playingById = playing;
    _emit();
  }

  /// Presence was taken down: nobody is playing anything, and a check still
  /// out lands nowhere.
  void _forgetPlaying() {
    _playingRead++;
    _lastPayloads = const [];
    _playingById = const {};
  }

  Future<void> _closePlaying() async {
    _playingClock?.cancel();
    await _playingSub?.cancel();
    await _keysSub?.cancel();
  }
}
