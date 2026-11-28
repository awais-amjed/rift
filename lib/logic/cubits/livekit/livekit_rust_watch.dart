part of 'livekit_cubit.dart';

/// Watched shares' pictures through the Rust watch connection, drawn by the
/// runner on the GPU, instead of through this room ([RustWatch] says why).
///
/// One watch connection per call, opened with the first share watched this
/// way and closed with the last. A share goes this way when it can, and the
/// way it always has otherwise:
/// - a build without stream textures, or `RIFT_WATCH_PATH=call`;
/// - a server that does not mint watch connections (its answer names the
///   voice identity instead, and joining with that would kick this device's
///   own voice connection out of the call). Not asked again this call: the
///   answer cannot change, and each asking delays the picture;
/// - anything else failing, before or after it opens, with a line in the log:
///   the shares it held go back to this room and stay there, so a picture
///   never changes paths twice. The next share watched tries Rust again, since
///   most failures end within milliseconds and most belong to one share.
///
/// Its sound comes on the same connection and Rust plays it
/// ([RustWatch.playsSound]), at what this room would play it at
/// ([_syncRustSound]); this room's copy is held meanwhile
/// ([_AudioReceptionMixin]).
mixin _RustWatchMixin
    on Cubit<LiveKitState>, _E2EEMixin, _ScreenshareMixin, _RoomEventsMixin {
  Future<APIResponse> shareToken({
    bool screenShare = false,
    bool soundShare = false,
    bool watch = false,
  });

  bool _hears(
    Room room,
    String identity, {
    required bool stream,
    bool playedElsewhere = false,
  });

  /// What each share's sound was last set to in Rust, and the output, so a
  /// roster sync that changes neither costs nothing.
  final Map<String, double> _rustVolumes = {};
  String? _rustOutput;

  /// Shares watched through Rust whose sound Rust could not play: this room
  /// plays it instead, and the picture stays where it is. Until the share is
  /// unwatched, as Rust does not play it again before then.
  final Set<String> _rustSoundGaveOut = {};

  /// The room the watch connection was opened beside, and the opening, which
  /// two shares watched together wait on as one. Null while none is open.
  Room? _rustWatchRoom;
  Future<bool>? _rustWatchOpening;

  /// This call's server does not mint watch connections. Cleared when the
  /// call's room goes: the next room may be on another server.
  bool _noWatchConnections = false;

  /// The watch connection gave out in this call, so the call's own connection
  /// may be what shows a share, and that plays no H265. It stays said for the
  /// rest of the call: a GPU that fails on H265 would fail again, and take
  /// everybody's picture through another step up and down to do it.
  bool _rustWatchGaveOut = false;

  /// The last `receives` this device published for the watch connection,
  /// which may not publish it itself: cleared when that connection goes, so
  /// no sharer goes on hearing of trouble nobody is having.
  String? _receivesSaid;

  void _noteRustWatchGaveOut() {
    if (_rustWatchGaveOut) return;
    _rustWatchGaveOut = true;
    unawaited(_publishSelfState());
  }

  /// The last closing of the watch connection. An opening waits for it: Rust
  /// takes a start and a stop in whichever order they reach it, and a stop
  /// overtaken by the start after it would close the new connection.
  Future<void> _rustWatchClosed = Future.value();

  StreamSubscription<WatchEvent>? _rustWatchEvents;

  /// Shares on their way to being watched through Rust, by identity.
  final Map<String, Future<bool>> _rustWatchPending = {};

  /// Receives [identity]'s picture through the watch connection; false when
  /// it cannot, and the caller subscribes in this room instead. Answers at
  /// once for a share it already holds.
  @override
  Future<bool> _watchThroughRust(String identity) {
    if (!RustWatch.available || _noWatchConnections) return Future.value(false);
    if (state.watchedPictures.containsKey(identity)) return Future.value(true);
    // One at a time per share: Watch pressed and the share published can
    // both ask, and a second texture would replace the first in Rust.
    final pending = _rustWatchPending[identity];
    if (pending != null) return pending;
    // The beginning itself is kept and returned, not what `whenComplete`
    // gives back: that one waits on whatever its callback returns, and
    // `remove` returns the entry. Kept, the entry was that very future,
    // waiting on itself, and every press of Watch stopped there — through
    // Rust nobody was told you watch, and a server that refused the watch
    // connection left the sharer's avatar where the picture should be.
    final begun = _beginRustWatch(identity);
    _rustWatchPending[identity] = begun;
    unawaited(begun.whenComplete(() => _rustWatchPending.remove(identity)));
    return begun;
  }

  Future<bool> _beginRustWatch(String identity) async {
    final room = state.room;
    if (room == null) return false;
    // Your own phone's stream is a local track: nothing to receive.
    if (identity == room.localParticipant?.identity) return false;

    if (!await _openRustWatch(room)) return false;
    if (_rustWatchRoom != room) return false;

    final textureId = await RustWatch.watch(identity);
    if (textureId == null) {
      await _fallBackFromRust('no texture for $identity');
      return false;
    }
    // Stopped watching, or the call moved on, while the texture was made.
    if (_rustWatchRoom != room ||
        !state.subscribedScreenshares.contains(identity)) {
      await RustWatch.unwatch(identity, textureId);
      // Closed when it holds nothing else, as [_unwatchThroughRust] does: no
      // later unwatch will, since this one was never among the pictures.
      if (_rustWatchRoom == room &&
          state.watchedPictures.isEmpty &&
          _rustWatchPending.keys.every((other) => other == identity)) {
        _rustWatchRoom = null;
        _rustWatchOpening = null;
        await _closeRustWatch();
        if (_rustWatchRoom == null) _clearReceives();
      }
      return false;
    }
    emit(
      state.copyWith(
        watchedPictures: {
          ...state.watchedPictures,
          identity: WatchedPicture(textureId: textureId),
        },
      ),
    );
    // Not received twice: this room's copy stays held.
    _syncPictureReception();
    // Now, not with the next roster change, which a quiet call may not have:
    // this room's copy of the sound held, and Rust told how loud to play it,
    // or it plays at nothing.
    _syncAudioReception();
    HelperMethods.printDebug('[LiveKit] watching $identity through Rust');
    return true;
  }

  /// Stops receiving [identity]'s picture through the watch connection, and
  /// closes the connection when it was the last. False when it held nothing.
  @override
  Future<bool> _unwatchThroughRust(String identity) async {
    final picture = state.watchedPictures[identity];
    if (picture == null) return false;
    emit(
      state.copyWith(
        watchedPictures: Map.of(state.watchedPictures)..remove(identity),
      ),
    );
    _rustVolumes.remove(identity);
    _rustSoundGaveOut.remove(identity);
    await RustWatch.unwatch(identity, picture.textureId);
    // Not while another is on its way: it is about to use the connection.
    if (state.watchedPictures.isEmpty &&
        _rustWatchPending.isEmpty &&
        _rustWatchRoom != null) {
      _rustWatchRoom = null;
      _rustWatchOpening = null;
      await _closeRustWatch();
      // After the close, so a report sent before it has landed. Not when a
      // watch opened another connection meanwhile: what it says is its own.
      if (_rustWatchRoom == null) _clearReceives();
    }
    return true;
  }

  /// Lets go of every picture held for a share no longer watched — a sharer
  /// who left, or Stop watching with a share already gone.
  @override
  void _letGoOfUnwatchedPictures() {
    for (final identity in state.watchedPictures.keys.toList()) {
      if (!state.subscribedScreenshares.contains(identity)) {
        unawaited(_unwatchThroughRust(identity));
      }
    }
  }

  /// The last opening begun, kept when the room it was for has gone: the
  /// next waits for it, so a stale opening's stop never lands after the
  /// next one's start and closes it.
  Future<bool> _lastRustWatchStart = Future.value(false);

  Future<bool> _openRustWatch(Room room) {
    if (_rustWatchRoom == room) {
      return _rustWatchOpening ?? Future.value(true);
    }
    _rustWatchRoom = room;
    final after = _lastRustWatchStart;
    return _rustWatchOpening = _lastRustWatchStart = _startRustWatch(
      room,
      after: after,
    );
  }

  Future<bool> _startRustWatch(Room room, {required Future<bool> after}) async {
    final encryption = callEncryption;
    if (encryption == null) return _rustWatchRefused(room, 'no call key');
    final response = await shareToken(watch: true);
    if (_rustWatchRoom != room) return false;
    final data = response.data;
    final token = data is Map ? data['token'] : null;
    final url = data is Map ? data['livekit_url'] : null;
    final identity = data is Map ? data['identity'] : null;
    if (!response.success || token is! String || url is! String) {
      return _rustWatchRefused(room, response.error ?? 'no token');
    }
    if (identity is! String || !ParticipantIdentity.isWatch(identity)) {
      _noWatchConnections = true;
      return _rustWatchRefused(
        room,
        'the server does not mint watch connections',
      );
    }

    _rustWatchEvents ??= RustWatch.events.listen(_onRustWatchEvent);
    // An opening for a room before this one finishes first, closing what it
    // opened, then the close itself.
    await after;
    await _rustWatchClosed;
    if (_rustWatchRoom != room) return false;
    final error = await RustWatch.start(
      url: url,
      token: token,
      key: encryption.key,
      keyIndex: encryption.index,
    );
    if (error != null) return _rustWatchRefused(room, error);
    if (_rustWatchRoom != room) {
      await _closeRustWatch();
      return false;
    }
    // Every key the call holds, not only the current one: a share begun
    // before a rotation is still sealed under its old key, which this ring
    // must have too or the share shows nothing. Oldest first, so the current
    // one wins a slot two versions share.
    for (final held in List.of(_callKeysHeld)) {
      await RustWatch.addKey(held.key, held.index);
    }
    return true;
  }

  /// An opening for [room] failed. Nothing is cleared, and no step down
  /// asked, when the call has moved on to another room since: that one's
  /// opening may be under way.
  bool _rustWatchRefused(Room room, String why) {
    if (_rustWatchRoom != room) return false;
    HelperMethods.printDebug(
      '[LiveKit] watching through the call instead of Rust: $why',
    );
    _rustWatchRoom = null;
    _rustWatchOpening = null;
    _noteRustWatchGaveOut();
    return false;
  }

  void _onRustWatchEvent(WatchEvent event) {
    switch (event.kind) {
      case WatchEventKind.pictureSize:
        final picture = state.watchedPictures[event.shareIdentity];
        if (picture == null) return;
        emit(
          state.copyWith(
            watchedPictures: {
              ...state.watchedPictures,
              event.shareIdentity: picture.sized(event.width, event.height),
            },
          ),
        );
      case WatchEventKind.lost:
        if (_rustWatchRoom == null) return;
        unawaited(_fallBackFromRust(event.reason));
      case WatchEventKind.soundLost:
        if (!state.watchedPictures.containsKey(event.shareIdentity)) return;
        HelperMethods.printDebug(
          '[LiveKit] playing a share\'s sound through the call: '
          '${event.reason}',
        );
        _rustSoundGaveOut.add(event.shareIdentity);
        _syncAudioReception();
      case WatchEventKind.receives:
        // From a connection being closed: cleared after, not said again.
        if (_rustWatchRoom == null) return;
        unawaited(_sayReceives(event.receives));
    }
  }

  /// Publishes how the watch connection receives the shares it watches,
  /// while that is badly, for their sharers' logs
  /// (`watching/receive_report.rs`).
  Future<void> _sayReceives(String value) async {
    final local = state.room?.localParticipant;
    if (local == null) return;
    _receivesSaid = value;
    try {
      await local.setAttributes({VoiceAttributes.receivesKey: value});
    } catch (e) {
      HelperMethods.printDebug('[LiveKit] saying how shares are received: $e');
    }
  }

  /// Takes back a report of shares received badly: the connection it was
  /// about is closed, and the sharer would read it as fresh, since a share
  /// from the same device again has the same identity.
  void _clearReceives() {
    final said = _receivesSaid;
    if (said != null && said != '{}') unawaited(_sayReceives('{}'));
    _receivesSaid = null;
  }

  /// The Rust path gave out mid-call: the shares it held go back to this
  /// room. A share watched from here on may open a new connection, even
  /// before this ends, so nothing about the connection is touched after the
  /// first wait.
  Future<void> _fallBackFromRust(String why) async {
    HelperMethods.printDebug(
      '[LiveKit] watching through the call instead of Rust: $why',
    );
    _noteRustWatchGaveOut();
    final held = state.watchedPictures.keys.toList();
    await _endRustWatch();
    final room = state.room;
    if (room == null) return;
    for (final identity in held) {
      if (!state.subscribedScreenshares.contains(identity)) continue;
      final participant = room.remoteParticipants[identity];
      for (final pub in participant?.videoTrackPublications ?? const []) {
        if (pub.source != TrackSource.screenShareVideo) continue;
        try {
          await pub.subscribe();
          _syncPictureReception();
          await pub.setVideoQuality(VideoQuality.HIGH);
        } catch (e) {
          HelperMethods.printDebug(
            '[LiveKit] back to the call for $identity: $e',
          );
        }
      }
    }
    _syncParticipants();
  }

  /// Closes the watch connection and lets go of its textures — the call's
  /// room going, for whatever reason, or the connection failing.
  Future<void> _endRustWatch() async {
    _noWatchConnections = false;
    final textures = state.watchedPictures.values
        .map((p) => p.textureId)
        .toList();
    final wasOpen = _rustWatchRoom != null || textures.isNotEmpty;
    _rustWatchRoom = null;
    _rustWatchOpening = null;
    _rustVolumes.clear();
    _rustSoundGaveOut.clear();
    _clearReceives();
    if (!wasOpen) return;
    if (state.watchedPictures.isNotEmpty) {
      emit(state.copyWith(watchedPictures: const {}));
    }
    // Stopped first: once it returns, nothing marks the textures.
    await _closeRustWatch();
    await RustWatch.disposeAll(textures);
  }

  Future<void> _closeRustWatch() =>
      _rustWatchClosed = _rustWatchClosed.then((_) => RustWatch.stop());

  /// Plays each share Rust holds at what this room would play its sound at:
  /// its own volume times the call's, or nothing while muted, deafened or
  /// listening only to somebody else. Runs with every change to what is
  /// heard ([_syncAudioReception]) and to a volume or mute.
  @override
  void _syncRustSound() {
    // The call first: asking whether Rust plays sound reaches into Rust.
    final room = state.room;
    if (room == null || state.watchedPictures.isEmpty) return;
    if (!RustWatch.playsSound) return;
    final app = _appCubit.state;
    if (app.streamOutputId != _rustOutput) {
      _rustOutput = app.streamOutputId;
      RustWatch.setOutput(_rustOutput);
    }
    for (final identity in state.watchedPictures.keys) {
      // Asked as the call would hear it, were it not played here.
      final volume =
          _hears(room, identity, stream: true, playedElsewhere: false)
          ? CallVolume.of(
              app.settingFor(
                ParticipantIdentity.settingsKeyOf(
                  identity,
                  screenAudio: true,
                  localIdentity: room.localParticipant?.identity,
                ),
              ),
              app.outputVolume,
            )
          : 0.0;
      if (_rustVolumes[identity] == volume) continue;
      _rustVolumes[identity] = volume;
      unawaited(RustWatch.setVolume(identity, volume));
    }
  }

  /// The call moved to a new key version; shares started after it are
  /// sealed under it.
  @override
  void _rustWatchKeyMoved() {
    final encryption = callEncryption;
    if (_rustWatchRoom == null || encryption == null) return;
    unawaited(RustWatch.addKey(encryption.key, encryption.index));
  }

  Future<void> _closeRustWatchEvents() async {
    await _rustWatchEvents?.cancel();
    _rustWatchEvents = null;
  }
}
