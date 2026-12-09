import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/share_about.dart';
import '../../../../../data/classes/watched_picture.dart';
import '../../../../../data/participant_identity.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../logic/cubits/server_members/server_members_cubit.dart';
import '../../../../../logic/cubits/share_about/share_about_cubit.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../../logic/services/participant_roster.dart';
import '../../../../../logic/services/participant_video.dart';
import '../../../../../logic/services/voice_attributes.dart';
import '../../../../../logic/services/voice_status_icons.dart';
import '../../../../common/context_menu/context_menu_watcher.dart';
import '../../../../common/context_menu_region.dart';
import '../../../../theme/theme_context.dart';
import '../../sidebar/widgets/participant_context_menu.dart';
import 'collapsed_participant_tile.dart';
import 'expanded_participant_tile.dart';
import 'stream_context_menu.dart';
import 'stream_fullscreen_page.dart';
import 'stream_view.dart';

/// Over the widget budget and one job: one participant's tile. The grid and
/// stage layouts are already their own widgets; what is left is the state they
/// share.
///
/// One participant's video or avatar, in the grid or on the stage.
///
/// Owns the LiveKit listener that keeps the rendered track fresh, the
/// screenshare subscription, and the auto-hide timer for the expanded
/// overlays. The two layouts are [CollapsedParticipantTile] and
/// [ExpandedParticipantTile].
class ParticipantTileWidget extends StatefulWidget {
  final Participant participant;

  /// Whether this cell shows the participant's *screen* rather than the
  /// participant. Passed in rather than read off the identity: a phone
  /// publishes its screen on the connection it already has, so one identity
  /// can own both kinds of cell. See `voiceTilesFor`.
  final bool isScreenshare;

  final bool isMuted;
  final VoidCallback? onTap;
  final bool isExpanded;

  /// How this stream is shown. Edge to edge and full screen are the
  /// stream's own page ([StreamFullscreenPage]), where a tap does nothing.
  final StreamView view;

  /// The page's own answer to the corner buttons: switch between edge to
  /// edge and full screen, or leave. Null in the call, where a button opens
  /// the page.
  final ValueChanged<StreamView>? onView;

  /// Called once the viewer has asked to watch this screen share; the grid
  /// brings it into focus. Stopping can happen away from the tile (the call
  /// bar, the stream's menu), so the grid watches for that itself.
  final VoidCallback? onWatchStarted;

  /// Told the shape of the grid tile's video. See [ShapeReportingVideo].
  final ValueChanged<double>? onAspectRatio;

  /// See [ExpandedParticipantTile.topInset].
  final double topInset;

  /// See [ExpandedParticipantTile.bottomInset].
  final double bottomInset;

  /// Back from this focused stream to the grid, from a button in its corner
  /// where a tap on it only shows or hides the controls (a phone's). Null
  /// where the tap itself goes back.
  final VoidCallback? onBack;

  /// Whether the focused stream's overlays show, where they follow the
  /// call's controls rather than their own countdown: shown and hidden by
  /// the same tap, they would otherwise each answer it differently.
  final bool? overlaysShown;

  const ParticipantTileWidget({
    super.key,
    required this.participant,
    required this.isScreenshare,
    this.isMuted = false,
    this.onTap,
    this.isExpanded = false,
    this.view = StreamView.inCall,
    this.onView,
    this.onWatchStarted,
    this.onAspectRatio,
    this.topInset = 0,
    this.bottomInset = 0,
    this.onBack,
    this.overlaysShown,
  });

  @override
  State<ParticipantTileWidget> createState() => _ParticipantTileWidgetState();
}

class _ParticipantTileWidgetState extends State<ParticipantTileWidget> {
  /// How long the expanded overlays stay up after the pointer stops moving.
  static const _hideDelay = Duration(seconds: 2);

  TrackPublication? _videoPub;
  bool _showOverlays = true;

  /// Starts from the saved pin, not from false: the stats overlay's own pin
  /// reads the saved value, so a fresh tile drew a pinned pin and then faded
  /// the stats away with everything else two seconds into the next stream.
  late bool _statsPinned;
  Timer? _hideTimer;

  /// Something opened from the stage is up over it, drawn in the overlay —
  /// the volume's standing track, a menu — so the pointer on it is off the
  /// stage as far as [_onActivity] can tell. The overlays stay until it goes:
  /// they faded mid-drag, and took the speaker the track rises from.
  bool _held = false;

  bool get _isScreenshare => widget.isScreenshare;

  @override
  void initState() {
    super.initState();
    _statsPinned = context.read<AppCubit>().state.statsOverlayPinned;
    _updateVideoTrack();
    widget.participant.addListener(_onParticipantChanged);

    if (widget.isExpanded) _scheduleHide();

    // Nothing to arrange for your own screen: the track is local, already in
    // hand, and there is no subscription to hold off.
    if (_isScreenshare && widget.participant is! LocalParticipant) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final livekitCubit = context.read<LiveKitCubit>();
        if (!livekitCubit.state.subscribedScreenshares.contains(
          widget.participant.identity,
        )) {
          livekitCubit.unsubscribeFromScreenshare(widget.participant.identity);
        }
      });
    }
  }

  @override
  void didUpdateWidget(ParticipantTileWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.participant != widget.participant) {
      oldWidget.participant.removeListener(_onParticipantChanged);
      widget.participant.addListener(_onParticipantChanged);
    }

    if (oldWidget.isExpanded != widget.isExpanded) {
      if (widget.isExpanded) {
        setState(() => _showOverlays = true);
        _scheduleHide();
      } else {
        _hideTimer?.cancel();
        setState(() => _showOverlays = true);
      }
    }
  }

  @override
  void dispose() {
    widget.participant.removeListener(_onParticipantChanged);
    _hideTimer?.cancel();
    while (_toldOuter.isNotEmpty) {
      _toldOuter.removeLast().onClosed();
    }
    super.dispose();
  }

  /// Whether the stream carries sound to turn up or down. A desktop's
  /// stream is a connection of its own, so all its sound is the stream's; a
  /// phone streams on its owner's connection, beside their voice. Your own
  /// phone's stream sends you nothing back.
  bool get _hasSound =>
      widget.participant is! LocalParticipant &&
      widget.participant.audioTrackPublications.any(
        (pub) =>
            pub.source == TrackSource.screenShareAudio ||
            ParticipantIdentity.isScreenshare(widget.participant.identity),
      );

  void _onParticipantChanged() {
    if (mounted) setState(_updateVideoTrack);
  }

  void _updateVideoTrack() {
    _videoPub = ParticipantVideo.activePublication(
      widget.participant.videoTrackPublications,
      isScreenshare: _isScreenshare,
    );
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_statsPinned || _held) return;
    _hideTimer = Timer(_hideDelay, () {
      if (mounted && widget.isExpanded) {
        setState(() => _showOverlays = false);
      }
    });
  }

  /// Any pointer movement over the stage brings the overlays back and
  /// restarts the countdown.
  void _onActivity() {
    if (!widget.isExpanded) return;
    if (!_showOverlays) setState(() => _showOverlays = true);
    _scheduleHide();
  }

  void _onStatsPinnedChanged(bool pinned) {
    setState(() {
      _statsPinned = pinned;
      if (pinned) _showOverlays = true;
    });
    if (pinned) {
      _hideTimer?.cancel();
    } else {
      _scheduleHide();
    }
  }

  Future<void> _subscribeToScreenshare() {
    widget.onWatchStarted?.call();
    return context.read<LiveKitCubit>().subscribeToScreenshare(
      widget.participant.identity,
    );
  }

  void _show(StreamView view) {
    if (widget.onView case final onView?) {
      onView(view);
      return;
    }
    StreamFullscreenPage.open(
      context,
      participant: widget.participant,
      isMuted: widget.isMuted,
      view: view,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<LiveKitCubit, LiveKitState>(
      builder: (context, livekitState) {
        // Read again on every rebuild, not only when the participant says it
        // changed: a stream opened full size builds this tile before its track
        // arrives, and the arrival did not reach it — it stayed on the avatar.
        _updateVideoTrack();
        // Camera tiles are always "subscribed"; streams are opt-in, your own
        // included. A desktop's comes back as a connection like anyone
        // else's; a phone's is a local track, but it is hidden and shown the
        // same way, or a phone could not put its own stream away.
        final isSubscribed =
            !_isScreenshare ||
            livekitState.subscribedScreenshares.contains(
              widget.participant.identity,
            );

        final themeState = context.theme;
        // A share watched through the Rust watch connection has no track in
        // this room: its picture is the runner's texture instead.
        final picture = _isScreenshare && isSubscribed
            ? livekitState.watchedPictures[widget.participant.identity]
            : null;
        final track = isSubscribed && picture == null ? _videoPub?.track : null;
        final videoTrack = track is VideoTrack ? track : null;
        final isWatching =
            _isScreenshare &&
            isSubscribed &&
            (videoTrack != null || picture != null);
        // The identity carries a device segment (and a screenshare
        // suffix), so everything about the *person* — their name, their
        // gradient — keys off the user id inside it instead.
        final userId = ParticipantIdentity.userIdOf(
          widget.participant.identity,
        );
        // `participant.name` is the display name frozen into the LiveKit
        // token at mint time, and tokens are cached for their full hour —
        // so a rename mid-call left the old name on the tile even after a
        // reconnect. The roster is the live copy.
        final name = context.watch<ServerMembersCubit>().state.nameFor(
          userId,
          widget.participant.name,
        );
        final isDeafened = context.select<AppCubit, bool>(
          (cubit) => ParticipantRoster.isDeafened(
            cubit.state.participants,
            widget.participant.identity,
          ),
        );
        // Only ever true for a screen share's own connection.
        final isPaused = context.select<AppCubit, bool>(
          (cubit) => ParticipantRoster.isSharePaused(
            cubit.state.participants,
            widget.participant.identity,
          ),
        );

        // Dead in CS2 (#27), as the sidebar marks it, from the same roster.
        final cs2Mark = context.select<AppCubit, VoiceStatusIcon?>(
          (cubit) => ParticipantRoster.cs2Mark(
            cubit.state.participants,
            widget.participant.identity,
          ),
        );

        final sentQuality = context.select<AppCubit, String?>(
          (cubit) => ParticipantRoster.shareQuality(
            cubit.state.participants,
            widget.participant.identity,
          ),
        );

        // What the share says it shows (#24), opened by this server's
        // context; never for a person's own tile.
        final about = context.select<ShareAboutCubit, ShareAbout?>(
          (cubit) => _isScreenshare ? cubit.state.byUser[userId] : null,
        );

        // A stream opens a menu for its sound — your own desktop's too,
        // since it comes back to you as a connection with its sound on it.
        // A phone's own stream is a local track with no sound coming back,
        // so its menu is still you.
        final isPhoneOwnStream = widget.participant is LocalParticipant;
        // An unopened stream has nothing to focus but a button, so the
        // whole tile is the button. A click on the button itself only
        // focused the tile, and a second one was needed to watch.
        final opensStream = _isScreenshare && !isSubscribed;
        final onTap = widget.view.isAlone
            ? null
            : opensStream
            ? _subscribeToScreenshare
            : widget.onTap;
        final onView = isWatching ? _show : null;
        final room = livekitState.room;
        final ownerCamera = isWatching && room != null && widget.isExpanded
            ? ParticipantVideo.ownerCamera(room, widget.participant.identity)
            : null;
        final soundKey = isWatching && _hasSound
            ? ParticipantIdentity.settingsKeyOf(
                widget.participant.identity,
                screenAudio: true,
                localIdentity: livekitState.room?.localParticipant?.identity,
              )
            : null;
        return ContextMenuWatcher(
          onOpened: _heldOpen,
          onClosed: _heldClosed,
          child: ContextMenuRegion(
            contextMenu: _isScreenshare && !isPhoneOwnStream
                ? StreamContextMenu(
                    identity: widget.participant.identity,
                    ownerName: name,
                  )
                : ParticipantContextMenu(
                    identity: widget.participant.identity,
                    name: name,
                    isLocal: widget.participant is LocalParticipant,
                  ),
            child: MouseRegion(
              cursor: onTap != null
                  ? SystemMouseCursors.click
                  : MouseCursor.defer,
              child: GestureDetector(
                onTap: onTap,
                behavior: HitTestBehavior.opaque,
                child: widget.isExpanded
                    ? ExpandedParticipantTile(
                        videoTrack: videoTrack,
                        picture: picture,
                        name: name,
                        userId: userId,
                        isMicEnabled: VoiceAttributes.isMicOpen(
                          widget.participant,
                        ),
                        isMuted: widget.isMuted,
                        isPushToTalkIdle: VoiceAttributes.isPushToTalkIdle(
                          widget.participant.attributes,
                        ),
                        isClipping: VoiceAttributes.isClipping(
                          widget.participant.attributes,
                        ),
                        cs2Mark: cs2Mark,
                        isDeafened: isDeafened,
                        isScreenshare: _isScreenshare,
                        shareIdentity: _isScreenshare
                            ? widget.participant.identity
                            : null,
                        isPaused: isPaused,
                        sentQuality: sentQuality,
                        about: about,
                        showWatchButton: _isScreenshare && !isSubscribed,
                        isWatching: isWatching,
                        view: widget.view,
                        onView: onView,
                        soundKey: soundKey,
                        ownerCamera: ownerCamera,
                        showOverlays: widget.overlaysShown ?? _showOverlays,
                        onBack: widget.onBack,
                        statsPinned: _statsPinned,
                        onActivity: _onActivity,
                        onWatch: _subscribeToScreenshare,
                        onStatsPinnedChanged: _onStatsPinnedChanged,
                        topInset: widget.topInset,
                        bottomInset: widget.bottomInset,
                      )
                    : _buildCollapsed(
                        themeState: themeState,
                        videoTrack: videoTrack,
                        picture: picture,
                        name: name,
                        userId: userId,
                        isDeafened: isDeafened,
                        cs2Mark: cs2Mark,
                        isPaused: isPaused,
                        sentQuality: sentQuality,
                        about: about,
                        isSubscribed: isSubscribed,
                        isWatching: isWatching,
                        onView: onView,
                        soundKey: soundKey,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Passed on to the watcher above, the room's, which keeps the call's own
  /// controls up for the same reason. Each open is told one close, kept from
  /// the opening: a tile that goes with its menu up (its owner leaves) still
  /// tells the room, which counts them, or the bar would never fade again.
  final List<ContextMenuWatcher> _toldOuter = [];

  void _heldOpen() {
    _held = true;
    _hideTimer?.cancel();
    if (mounted && !_showOverlays) setState(() => _showOverlays = true);
    if (mounted) {
      final outer = ContextMenuWatcher.maybeOf(context);
      if (outer != null) {
        _toldOuter.add(outer);
        outer.onOpened();
      }
    }
  }

  void _heldClosed() {
    _held = false;
    if (_toldOuter.isNotEmpty) _toldOuter.removeLast().onClosed();
    if (!mounted) return;
    _scheduleHide();
  }

  /// The grid tile, which is the only layout that glows while its owner talks.
  ///
  /// Speaking comes from the published roster rather than from
  /// `participant.isSpeaking`, so this tile and the same person's row in the
  /// sidebar light up together. See [ParticipantRoster.isSpeaking].
  Widget _buildCollapsed({
    required ThemeState themeState,
    required VideoTrack? videoTrack,
    required WatchedPicture? picture,
    required String name,
    required String userId,
    required bool isDeafened,
    required VoiceStatusIcon? cs2Mark,
    required bool isPaused,
    required String? sentQuality,
    required ShareAbout? about,
    required bool isSubscribed,
    required bool isWatching,
    required ValueChanged<StreamView>? onView,
    required String? soundKey,
  }) {
    return BlocSelector<AppCubit, AppState, bool>(
      selector: (appState) => ParticipantRoster.isSpeaking(
        appState.participants,
        widget.participant.identity,
        fallback: widget.participant.isSpeaking,
      ),
      builder: (context, isSpeaking) {
        return CollapsedParticipantTile(
          videoTrack: videoTrack,
          picture: picture,
          isSpeaking: isSpeaking && !widget.isMuted,
          name: name,
          userId: userId,
          isMicEnabled: VoiceAttributes.isMicOpen(widget.participant),
          isMuted: widget.isMuted,
          isPushToTalkIdle: VoiceAttributes.isPushToTalkIdle(
            widget.participant.attributes,
          ),
          isClipping: VoiceAttributes.isClipping(widget.participant.attributes),
          cs2Mark: cs2Mark,
          isDeafened: isDeafened,
          isScreenshare: _isScreenshare,
          shareIdentity: _isScreenshare ? widget.participant.identity : null,
          isPaused: isPaused,
          sentQuality: sentQuality,
          about: about,
          showWatchButton: _isScreenshare && !isSubscribed,
          isWatching: isWatching,
          onView: onView,
          soundKey: soundKey,
          onWatch: _subscribeToScreenshare,
          onAspectRatio: widget.onAspectRatio,
        );
      },
    );
  }
}
