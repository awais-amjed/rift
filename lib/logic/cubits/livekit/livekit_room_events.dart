part of 'livekit_cubit.dart';

/// Over the cubit-part budget and one job: answering the room's events. It is a
/// list of listeners, each short.
mixin _RoomEventsMixin
    on Cubit<LiveKitState>, _E2EEMixin, _ParticipantMixin, _ShareStartedMixin {
  List<EventsListener<RoomEvent>> get _listeners;
  Map<String, Set<String>> get _watchingSeen;
  WatchResume get _watchResume;
  SoundboardCubit? get _soundboardCubit;
  void _hearCs2(String identity, DeadReport report);
  void _forgetCs2(String identity);
  void _tellJoinerCs2(Participant participant);
  void _announceCs2();
  ScreenshareCubit? get _screenshareCubit;
  void _syncParticipants({bool speakingOnly});
  Future<void> _publishSelfState();
  ClipRecorder get _clipRecorder;
  void _syncClipping();
  void _noticeClippers();
  void _hearClip(String identity, int seconds);

  /// Implemented by [_LiveKitConnectionMixin]; a dropped call joins again
  /// through the same path as a click.
  Future<void> connectToChannel({
    required String channelId,
    required String serverId,
    bool? micEnabled,
    bool? cameraEnabled,
  });

  /// Implemented by [_DmCallConnectMixin], for the same reason.
  Future<void> rejoinDmCall();

  /// Implemented by [_LiveKitLeaveMixin]: a call given up on is left.
  Future<void> disconnect();

  Future<void> _checkReceivers();
  void _applyScreenshareQualitySettings(Participant participant);
  void _onRemoteAudioArrived(RemoteTrackPublication publication);
  void _onRemoteAudioMayHaveGone();

  Future<bool> _watchThroughRust(String identity);
  void _letGoOfUnwatchedPictures();
  void _syncPictureReception();
  void _noteDecryption(TrackE2EEStateEvent e);
  void _noteVoiceDecryption(TrackE2EEStateEvent e);
  void _noteSubscriptionFailed(TrackSubscriptionExceptionEvent e);
  void _noteSpeakers();
  void _resetSilentVoices();

  /// Public because the connection mixin wires this up when a room is
  /// created — cubit-internal, not part of the UI-facing API.
  EventsListener<RoomEvent> setupRoomListeners(Room room) {
    final listener = room.createListener();
    _listeners.add(listener);
    _watchingSeen.clear();
    _resetSilentVoices();

    listener
      // Whoever was here before us is filled in after `room.connect` returns,
      // so the list sent at the connect named nobody — see [VoicePrivacy].
      ..on<RoomConnectedEvent>((e) => _applyVoicePrivacy(e.room))
      // A full reconnect starts a server session that lets everyone hear you
      // and publishes the mic again before this hears it is back.
      ..on<RoomReconnectingEvent>((e) {
        HelperMethods.printDebug('[LiveKit] connection lost, reconnecting');
        _watchReconnect(room);
        _holdMicThroughRestart();
        // Nothing is kept while the room may not have the clipping flag.
        _clipRecorder.pause();
      })
      // What a report needs to tell a call that came back from one that sat
      // half-connected: a drop, each try, and how it ended.
      ..on<RoomResumingEvent>((e) {
        HelperMethods.printDebug('[LiveKit] connection lost, resuming');
        _watchReconnect(room);
      })
      ..on<RoomAttemptReconnectEvent>((e) {
        HelperMethods.printDebug(
          '[LiveKit] reconnect try ${e.attempt} of ${e.maxAttemptsRetry} '
          'in ${e.nextRetryDelaysInMs} ms',
        );
        _watchReconnect(room);
      })
      ..on<RoomReconnectedEvent>((e) {
        HelperMethods.printDebug('[LiveKit] reconnected');
        _stopWatchingReconnect();
        // Who the server said was speaking may be stale: every voice gets
        // its grace again.
        _resetSilentVoices();
        _releaseMicAfterRestart();
        _syncClipping();
        // A report sent while the connection was out may never have left.
        _announceCs2();
        emit(state.copyWith(arrivals: state.arrivals + 1));
        // A key rotated while the connection was out was rung for on a
        // doorbell nobody here heard: asked for now, or the call stays on
        // the old key and hears nobody new.
        final channelId = state.currentChannelId;
        if (channelId != null) unawaited(_onKeyDoorbell(channelId));
      })
      ..on<TrackE2EEStateEvent>(_noteDecryption)
      ..on<TrackE2EEStateEvent>(_noteVoiceDecryption)
      ..on<TrackSubscriptionExceptionEvent>(_noteSubscriptionFailed)
      ..on<ParticipantConnectedEvent>((e) {
        final identity = e.participant.identity;
        if (ParticipantIdentity.isWatch(identity)) {
          // Somebody already here starting to watch: nobody arrived. It is
          // still a connection your voice's permissions must name.
          _applyVoicePrivacy();
          return;
        }
        // Their key before their audio: a frame cryptor with no key for a
        // participant drops their frames, and somebody who joined a moment
        // before you registered them would simply never be audible.
        unawaited(_registerParticipantKey(identity));
        // Nobody may receive your voice until named, while anyone is hidden.
        _applyVoicePrivacy();
        _seedWatching(e.participant);
        if (ParticipantIdentity.isShare(identity)) {
          SoundService.instance.play(AppSound.stream);
          if (ParticipantIdentity.isScreenshare(identity)) {
            unawaited(_sayShareStarted(e.participant));
          }
        } else {
          SoundService.instance.play(AppSound.presence);
        }
        _syncParticipants();
        _applyStoredSettings();
        _noticeClippers();
        _tellJoinerCs2(e.participant);
      })
      // A joiner can be sent data only once their connection is up, which
      // is usually after they are first seen.
      ..on<ParticipantStateUpdatedEvent>((e) {
        if (e.participant is RemoteParticipant) _tellJoinerCs2(e.participant);
      })
      ..on<ParticipantDisconnectedEvent>((e) {
        final identity = e.participant.identity;
        if (ParticipantIdentity.isWatch(identity)) return;
        _watchingSeen.remove(identity);
        // Gone without anybody pressing Stop watching, so it may well be
        // back in a moment — see [WatchResume].
        if (state.subscribedScreenshares.contains(identity)) {
          _watchResume.remember([identity], DateTime.now());
        }
        _forgetStream(identity);
        _forgetCs2(identity);
        _onRemoteAudioMayHaveGone();
        if (ParticipantIdentity.isShare(identity)) {
          SoundService.instance.play(AppSound.stream, ending: true);
        } else {
          SoundService.instance.play(AppSound.presence, ending: true);
        }
        _syncParticipants();
      })
      ..on<TrackPublishedEvent>((e) {
        _seedWatching(e.participant);
        _syncParticipants();
        _applyStoredSettings();

        if (ParticipantIdentity.isSoundShare(e.participant.identity)) {
          // A shared track is heard like a person: subscribed by default, and
          // turned down or off per listener. The one exception is the sharer,
          // who is already listening to it out of their own speakers — their
          // own share reaches them as any other participant would, so it has
          // to be dropped explicitly or they hear themselves twice over.
          if (_isOwnShare(e.participant.identity) && e.publication.subscribed) {
            e.publication.unsubscribe();
          }
        } else if (_isStreamTrack(e.participant, e.publication)) {
          // A phone streams on the connection it talks on, so its stream
          // starting is a track arriving, not somebody joining.
          if (!ParticipantIdentity.isScreenshare(e.participant.identity) &&
              e.publication.source == TrackSource.screenShareVideo) {
            SoundService.instance.play(AppSound.stream);
            unawaited(_sayShareStarted(e.participant));
          }
          if (!_watching(e.participant.identity)) {
            // Nobody watches it, so it is held, and so is its sound once that
            // arrives ([_PicturePauseMixin], [_AudioReceptionMixin]).
            _syncPictureReception();
          } else if (e.publication.source == TrackSource.screenShareVideo) {
            unawaited(_receiveWatchedPicture(e.participant, e.publication));
          } else if (!e.publication.subscribed) {
            e.publication.subscribe();
          }
        } else {
          _applyScreenshareQualitySettings(e.participant);
        }
      })
      ..on<TrackSubscribedEvent>((e) {
        _seedWatching(e.participant);
        _syncParticipants();
        // Their key, again, and this is the one that actually matters for
        // somebody who was already here when we arrived: `room.connect`
        // resolves before `remoteParticipants` is populated, so the sweep at
        // connect registers nobody, and `ParticipantConnected` only ever fires
        // for people who arrive *after* you. Whoever joined second heard
        // silence — connected, subscribed, and decrypting nothing.
        unawaited(_registerTrackKey(e.participant.identity));
        // A new receiver is where two can come to share an id.
        unawaited(_checkReceivers());
        // Counted whatever holds it: a held track still plays out, so on
        // Windows its going is what can stop the mic ([_CaptureReviveMixin]).
        // Counted only when heard, joining deafened, undeafening and the last
        // other voice leaving left the mic dead for whoever came next.
        _onRemoteAudioArrived(e.publication);
        // Your own share is dropped whatever else holds it. Kept while
        // deafened, undeafening turned it on, and you heard your own music
        // twice over.
        if (ParticipantIdentity.isSoundShare(e.participant.identity) &&
            _isOwnShare(e.participant.identity)) {
          e.publication.unsubscribe();
          return;
        }
        // Deafening drops the audio there is at that moment; the SDK
        // subscribes to every track that comes after it by itself. Somebody
        // joining, a mic published afresh, or rejoining the call while
        // deafened all used to play at full volume under a deafened icon.
        if (_staysDeafened(e.publication)) return;
        // Saved mute and volume, now that there is a track to put them on.
        // Publishing is too early: the track arrives after it, so somebody
        // who came back, or streamed again, was heard at full volume.
        _applyStoredSettings();

        // A sound share is heard like a person, so only a stream is left.
        if (!ParticipantIdentity.isSoundShare(e.participant.identity) &&
            _isStreamTrack(e.participant, e.publication)) {
          // A picture the Rust watch connection holds is not received here
          // as well ([_RustWatchMixin]); nor is one nobody watches.
          if (e.publication.source == TrackSource.screenShareVideo) {
            final identity = e.participant.identity;
            final resumed = !state.subscribedScreenshares.contains(identity);
            if (_watching(identity) &&
                !state.watchedPictures.containsKey(identity)) {
              e.publication.setVideoQuality(VideoQuality.HIGH);
              // A stream watched again after this device's own rejoin: its
              // sharer was in the room before us, so no publish announced
              // it, and this is the first word of it. It goes the way a
              // press of Watch sends it, or it came back on the call's own
              // connection, which plays no H265, while this device still
              // said it could. One heard inside the connect, before the
              // room is in the state, is sent once it is
              // ([_receiveResumedPictures]).
              if (resumed && state.room != null) {
                unawaited(_receiveWatchedPicture(e.participant, e.publication));
              }
            }
            _syncPictureReception();
          } else if (e.publication.source == TrackSource.screenShareAudio) {
            // Held, not dropped, while unwatched; asking may also resume a
            // stream that dropped out a moment ago, so the sync runs after.
            _watching(e.participant.identity);
            _syncAudioReception();
          }
        }
      })
      ..on<TrackUnsubscribedEvent>((e) => _onRemoteAudioMayHaveGone())
      ..on<TrackUnpublishedEvent>((e) {
        if (!ParticipantIdentity.isScreenshare(e.participant.identity) &&
            e.publication.source == TrackSource.screenShareVideo) {
          SoundService.instance.play(AppSound.stream, ending: true);
          _forgetStream(e.participant.identity);
        }
        _syncParticipants();
      })
      // Your own phone stream, which on a desktop would arrive as somebody
      // joining: the sharer hears it start and end like everyone else.
      ..on<LocalTrackPublishedEvent>((e) {
        // And your own key, on the cryptor LiveKit has just built for this
        // track. Your microphone is published *inside* `room.connect`, before
        // any key exists to index by — see [_registerTrackKey] for what that
        // costs. Every later publish comes through here too: unmuting, the
        // camera, a rebuilt track after the input device moved.
        unawaited(_registerTrackKey(e.participant.identity));
        // A new track is nobody's until named; a camera reaches the people
        // your voice is hidden from only once they are sent its id. One
        // published inside the connect finds no room in the state yet, and
        // is named by the list the connect sends after it.
        _applyVoicePrivacy();
        if (e.publication.source == TrackSource.screenShareVideo) {
          SoundService.instance.play(AppSound.stream);
        }
      })
      ..on<LocalTrackUnpublishedEvent>((e) {
        if (e.publication.source == TrackSource.screenShareVideo) {
          SoundService.instance.play(AppSound.stream, ending: true);
          _forgetStream(e.participant.identity);
          // Ended by the browser's own Stop sharing button, or by Android
          // taking the capture back, the share cubit heard nothing: the
          // button stayed lit, and pressing it toggled a new share on. Only
          // in the live room: a room being left takes its tracks with it, and
          // following the call says so itself.
          if (identical(room, state.room) &&
              room.connectionState == ConnectionState.connected) {
            _syncParticipants();
            unawaited(_screenshareCubit?.sdkShareEnded());
          }
        }
      })
      ..on<ActiveSpeakersChangedEvent>((e) {
        _syncParticipants(speakingOnly: true);
        _noteSpeakers();
      })
      ..on<TrackMutedEvent>((e) => _syncParticipants())
      ..on<TrackUnmutedEvent>((e) => _syncParticipants())
      // Server-side moderation state arrives via participant metadata and
      // permission updates (moderate_user edge function).
      ..on<ParticipantMetadataUpdatedEvent>((e) => _syncParticipants())
      // Somebody deafening themselves is published rather than visible —
      // see [VoiceAttributes].
      ..on<ParticipantAttributesChanged>((e) {
        if (VoiceAttributes.onlyReceives(e.attributes)) return;
        _syncParticipants();
        _cueWatching(e);
        if (e.attributes.containsKey(VoiceAttributes.clippingKey)) {
          _noticeClippers();
        }
      })
      ..on<ParticipantPermissionsUpdatedEvent>((e) => _syncParticipants())
      // What arrives on the data channel, and which one a packet is turns on
      // whether it has a sender: the server's moves and clip notices have
      // none, a soundboard press has its presser.
      ..on<DataReceivedEvent>((e) {
        // Staff pulling us into another channel, sent by the `move_user` edge
        // function. A packet from the LiveKit API has no sender; a member
        // can't fake that, and a member can't move anyone.
        final destination = VoiceSignal.moveDestination(
          data: e.data,
          topic: e.topic,
          fromServer: e.participant == null,
        );
        if (destination != null) {
          _onMovedTo(destination);
          return;
        }

        // The call itself has moved to another LiveKit. The channel is the
        // one we are already in, so nothing about the sidebar changes: the
        // rejoin mints a token, which names the node the call is on now.
        if (VoiceSignal.isRejoin(
          data: e.data,
          topic: e.topic,
          fromServer: e.participant == null,
        )) {
          final here = state.currentChannelId;
          final serverId = state.currentServerId;
          if (here != null && serverId != null) {
            unawaited(connectToChannel(channelId: here, serverId: serverId));
          }
          return;
        }

        // Somebody pressing a soundboard clip. Here the sender is the point:
        // it decides whose cooldown applies and whose mute is honoured, so a
        // packet without one is dropped rather than played.
        final soundId = SoundboardPlay.soundId(
          data: e.data,
          topic: e.topic,
          fromParticipant: e.participant != null,
        );
        if (soundId != null) {
          _soundboardCubit?.hear(
            userId: ParticipantIdentity.userIdOf(e.participant!.identity),
            soundId: soundId,
          );
          return;
        }

        // Somebody's own Rift saying they died in CS2, or are alive again
        // (#27). Only a person can say it, and only of themselves.
        final dead = DeadSignal.read(
          data: e.data,
          topic: e.topic,
          fromParticipant: e.participant != null,
        );
        if (dead != null) {
          _hearCs2(e.participant!.identity, dead);
          return;
        }

        // Somebody kept the last stretch of the call (CALLS.md, *Clipping a
        // call*). Sent by the server, which checked they are in the call, so
        // like a move it has no sender. Told at most once a minute per
        // person, decided here.
        final clipped = ClipSignal.read(
          data: e.data,
          topic: e.topic,
          fromServer: e.participant == null,
        );
        if (clipped != null) _hearClip(clipped.identity, clipped.seconds);
      })
      ..on<RoomDisconnectedEvent>((e) {
        HelperMethods.printDebug('[LiveKit] disconnected: ${e.reason?.name}');
        final reconnecting = _reconnectStall != null;
        _stopWatchingReconnect();
        // Only handle unexpected disconnects; intentional disconnects set state beforehand.
        if (state.connectionState != LiveKitConnectionState.connected) return;

        // The connection gave out rather than somebody ending the call, so
        // join the same channel again with a fresh token instead of leaving
        // the user outside it without a word. The token the SDK spent its
        // retries on is the likeliest reason those retries failed, and every
        // join mints its own.
        if (VoiceRejoin.rejoinsAfter(e.reason, reconnecting: reconnecting) &&
            _joinAgain()) {
          return;
        }

        // Given up: left the way a press of Leave leaves, so the room, its
        // listener, the keys and the call notification go with it. Emptying
        // the state here instead left `disconnect` no room to take down.
        unawaited(disconnect());
      });
    return listener;
  }

  /// Joins the call again from the start, for a connection that gave out:
  /// a channel's with a fresh token, a DM call's as its row says. False when
  /// there is no call to join.
  ///
  /// A DM call's room is the call's for as long as the row says so, and the
  /// call cubit hangs up when it stops; a connection that gave out is not
  /// the call ending.
  bool _joinAgain() {
    final channelId = state.currentChannelId;
    final serverId = state.currentServerId;
    if (channelId != null && serverId != null) {
      unawaited(connectToChannel(channelId: channelId, serverId: serverId));
      return true;
    }
    if (state.dmCall != null) {
      unawaited(rejoinDmCall());
      return true;
    }
    return false;
  }

  /// Runs while LiveKit reconnects the call, restarted at each of its tries;
  /// see [_watchReconnect].
  Timer? _reconnectStall;

  /// Gives a reconnect of [room] [K.callReconnectStall] to make its next
  /// move, and joins the call again from the start if it makes none.
  ///
  /// LiveKit's reconnect is a chain of tries, each ending in the next, a
  /// call that is back, or one given up on, which Rift joins again. One try
  /// that never ended stopped the chain: a friend's call sat half-connected
  /// for an hour, unable to publish their mic, while the room went on saying
  /// it was reconnecting (report 7b46f54f, Dec 3 2026; the hang itself is
  /// `third_party/livekit_client` patch 17). This catches any other wait
  /// with no end. A try waits at most a few timeouts of ten seconds, or up
  /// to a hundred for the network to come back, so the watch allows more.
  void _watchReconnect(Room room) {
    _reconnectStall?.cancel();
    _reconnectStall = Timer(K.callReconnectStall, () {
      _reconnectStall = null;
      if (isClosed || !identical(state.room, room)) return;
      if (state.connectionState != LiveKitConnectionState.connected) return;
      HelperMethods.printDebug('[LiveKit] reconnect stalled; joining again');
      _joinAgain();
    });
  }

  void _stopWatchingReconnect() {
    _reconnectStall?.cancel();
    _reconnectStall = null;
  }

  /// Joins [channelId] because a moderator said so.
  ///
  /// Goes through the selected channel rather than connecting here, so a move
  /// is the same journey as clicking the channel — token, key, connect, and the
  /// sidebar following along. The join sound is the only cue that it wasn't us:
  /// the pane changes underneath you either way, and silence would read as a
  /// glitch.
  void _onMovedTo(String channelId) {
    if (channelId == state.currentChannelId) return;
    SoundService.instance.play(AppSound.presence);
    _appCubit.setSelectedChannelId(channelId);
  }

  /// Records where [participant] already is, the first time this client
  /// hears of them. Everyone present when this client joins arrives without a
  /// `ParticipantConnected` (see `TrackSubscribedEvent` below), and an
  /// attribute change is only a change against something already known.
  void _seedWatching(Participant participant) {
    if (participant is! RemoteParticipant) return;
    _watchingSeen.putIfAbsent(
      participant.identity,
      () => VoiceAttributes.watchingOf(participant.attributes),
    );
  }

  /// Plays a tone when somebody else starts or stops watching a stream this
  /// client is sharing or watching — see [watchCues].
  void _cueWatching(ParticipantAttributesChanged e) {
    if (e.participant is! RemoteParticipant) return;
    if (!e.attributes.containsKey(VoiceAttributes.watchingKey)) return;
    final identity = e.participant.identity;
    final current = VoiceAttributes.watchingOf(e.participant.attributes);
    final cues = watchCues(
      watcher: identity,
      previous: _watchingSeen[identity],
      current: current,
      localIdentity: state.room?.localParticipant?.identity,
      watchedHere: state.subscribedScreenshares,
      live: _liveStreams(),
    );
    _watchingSeen[identity] = current;
    // One tone however many streams changed at once; the list is almost
    // always a single entry.
    if (cues.contains(WatchCue.started)) {
      SoundService.instance.play(AppSound.watchers);
    } else if (cues.contains(WatchCue.stopped)) {
      SoundService.instance.play(AppSound.watchers, ending: true);
    }
  }

  /// Holds [publication] if it is audio arriving while deafened, and says
  /// so. Undeafening turns it back on with everything else. Held, not
  /// unsubscribed ([_AudioReceptionMixin]).
  bool _staysDeafened(RemoteTrackPublication publication) {
    if (!state.isDeafenedEffective) return false;
    if (publication.kind != TrackType.AUDIO) return false;
    _syncAudioReception();
    return true;
  }

  /// Whether [publication] is part of somebody's stream, and so waits for
  /// them to be watched. A desktop streams on a `_screenshare` connection of
  /// its own; a phone publishes its screen beside its microphone, and was
  /// sent to everyone in the call whether they had asked to watch or not.
  static bool _isStreamTrack(
    Participant participant,
    TrackPublication publication,
  ) =>
      ParticipantIdentity.isScreenshare(participant.identity) ||
      publication.source == TrackSource.screenShareVideo ||
      publication.source == TrackSource.screenShareAudio;

  /// The streams on air in this call, by the identity a watcher records.
  Set<String> _liveStreams() {
    final room = state.room;
    if (room == null) return const {};
    bool streams(Participant p) =>
        ParticipantIdentity.isScreenshare(p.identity) ||
        p.videoTrackPublications.any(
          (pub) => pub.source == TrackSource.screenShareVideo,
        );
    return {
      for (final p in room.remoteParticipants.values)
        if (streams(p)) p.identity,
      if (room.localParticipant case final local? when streams(local))
        local.identity,
    };
  }

  /// Whether [identity]'s stream, which has just arrived, is one this client
  /// watches: already in the set, or one that dropped out a moment ago and
  /// is back, which is put in the set again here.
  bool _watching(String identity) {
    if (state.subscribedScreenshares.contains(identity)) return true;
    if (!_watchResume.take(identity, DateTime.now())) return false;
    HelperMethods.printDebug(
      '[LiveKit] Watching $identity again: its stream is back',
    );
    emit(
      state.copyWith(
        subscribedScreenshares: {...state.subscribedScreenshares, identity},
      ),
    );
    unawaited(_publishSelfState());
    return true;
  }

  /// A watched share's picture, just published: through the Rust watch
  /// connection where it can be, in this room where it cannot.
  ///
  /// Asked whatever the publication holds, for a track the server has not
  /// sent yet (`third_party/livekit_client/RIFT_PATCHES.md`, patch 8).
  Future<void> _receiveWatchedPicture(
    RemoteParticipant participant,
    RemoteTrackPublication publication,
  ) async {
    if (await _watchThroughRust(participant.identity)) return;
    // Stopped watching while the answer was awaited.
    if (!state.subscribedScreenshares.contains(participant.identity)) return;
    await publication.subscribe();
    _syncPictureReception();
    _applyScreenshareQualitySettings(participant);
  }

  /// Each stream watched again after this device's own rejoin, sent the way
  /// a press of Watch sends it, once the room is in the state. Its sharer
  /// was there before us, so it arrives inside `room.connect`, while the
  /// state still has no room: the Rust watch had none to open for, and the
  /// call's own connection, which plays no H265, took the picture (seen
  /// Nov 21 with two clients and a rejoin packet).
  // Its caller in the connection part resolves to its own abstract
  // declaration, which the unused-element check can't follow.
  // ignore: unused_element
  void _receiveResumedPictures() {
    final room = state.room;
    if (room == null) return;
    for (final participant in room.remoteParticipants.values) {
      final identity = participant.identity;
      if (!state.subscribedScreenshares.contains(identity) ||
          state.watchedPictures.containsKey(identity)) {
        continue;
      }
      final publication = participant.getTrackPublicationBySource(
        TrackSource.screenShareVideo,
      );
      if (publication == null) continue;
      unawaited(_receiveWatchedPicture(participant, publication));
    }
  }

  /// Stops counting [identity]'s stream as watched once it has ended. It
  /// stayed in the list, so the next stream from the same phone opened
  /// already watched, and the room was told this client was still watching.
  void _forgetStream(String identity) {
    if (!state.subscribedScreenshares.contains(identity)) return;
    emit(
      state.copyWith(
        subscribedScreenshares: Set<String>.from(state.subscribedScreenshares)
          ..remove(identity),
      ),
    );
    _letGoOfUnwatchedPictures();
    unawaited(_publishSelfState());
  }
}
