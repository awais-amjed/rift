import 'package:livekit_client/livekit_client.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/share_about.dart';
import '../../../../../data/classes/watched_picture.dart';
import '../../../../../data/constants.dart';
import '../../../../../logic/services/voice_status_icons.dart';
import '../../../../common/shared_backdrop.dart';
import '../../../../common/speaking_ring.dart';
import '../../../../theme/app_motion.dart';
import '../../../../theme/theme_context.dart';
import 'avatar_placeholder.dart';
import 'decrypted_video.dart';
import 'participant_name_badge.dart';
import 'shape_reporting_video.dart';
import 'share_paused_notice.dart';
import 'stream_about_badge.dart';
import 'stream_quality_badge.dart';
import 'stream_stats_poller.dart';
import 'stream_texture_view.dart';
import 'stream_view.dart';
import 'stream_view_buttons.dart';
import 'stream_watchers.dart';
import 'watch_stream_button.dart';

/// A participant as they appear in the grid: video or avatar in a rounded
/// card, name badge always visible, and a speaking ring that lights up.
class CollapsedParticipantTile extends StatelessWidget {
  final VideoTrack? videoTrack;

  /// A share watched through the Rust watch connection, drawn instead of a
  /// track ([StreamTextureView]).
  final WatchedPicture? picture;
  final bool isSpeaking;
  final String name;

  /// The *user* id, which picks the avatar's gradient so a participant looks
  /// the same here as in the sidebar. Not the LiveKit identity: that carries a
  /// device segment, so seeding with it gave the same person a different
  /// colour here, and a third one again for their screenshare.
  final String userId;
  final bool isMicEnabled;
  final bool isMuted;

  /// See [ParticipantNameBadge.isPushToTalkIdle].
  final bool isPushToTalkIdle;

  /// See [ParticipantNameBadge.isClipping].
  final bool isClipping;

  /// See [ParticipantNameBadge.cs2Mark].
  final VoiceStatusIcon? cs2Mark;
  final bool isDeafened;
  final bool isScreenshare;

  /// The stream's identity, for showing who is watching it ([StreamWatchers]),
  /// whether or not you are. Null on a camera tile.
  final String? shareIdentity;

  /// The stream's shared window is minimised or gone, so the picture is the
  /// last frame, or there is none yet — see [SharePausedNotice].
  final bool isPaused;

  /// What the sharer says the stream is sent at ("1080p · 60fps"), which the
  /// badge shows in place of the measured rate. Null for anything else.
  final String? sentQuality;

  /// What the share says it shows (#24), when this device could open it.
  final ShareAbout? about;
  final bool showWatchButton;

  /// Someone else's stream with its picture here, which has receive stats.
  final bool isWatching;

  /// Opens the stream edge to edge or full screen; null for a tile with no
  /// buttons for it.
  final ValueChanged<StreamView>? onView;

  /// See [StreamViewButtons.soundKey].
  final String? soundKey;
  final VoidCallback onWatch;

  /// Told the video's shape when one arrives. Null for tiles whose box does
  /// not follow the picture.
  final ValueChanged<double>? onAspectRatio;

  const CollapsedParticipantTile({
    super.key,
    required this.videoTrack,
    this.picture,
    required this.isSpeaking,
    required this.name,
    required this.userId,
    required this.isMicEnabled,
    required this.isMuted,
    this.isPushToTalkIdle = false,
    this.isClipping = false,
    this.cs2Mark,
    this.isDeafened = false,
    required this.isScreenshare,
    this.shareIdentity,
    this.isPaused = false,
    this.sentQuality,
    this.about,
    required this.showWatchButton,
    required this.isWatching,
    this.onView,
    this.soundKey,
    required this.onWatch,
    this.onAspectRatio,
  });

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final radius = BorderRadius.circular(K.radiusCard);

    return SpeakingRing(
      isSpeaking: isSpeaking,
      borderRadius: radius,
      bloom: 2.2,
      child: AnimatedContainer(
        duration: AppMotion.state,
        decoration: BoxDecoration(
          color: themeState.callTileBg,
          borderRadius: radius,
          // The same hairline speaking or not. Speech is the ring outside
          // the tile; a border swapping from 1px to 2px nudged the video
          // inside by a pixel every time someone started talking.
          border: Border.all(color: themeState.borderElevated),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(K.radiusCard - 1),
          // The badges and buttons are all painted after the picture, with
          // nothing between them, so they blur one copy of it.
          child: SharedBackdrop(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (picture case final picture?)
                  StreamTextureView(
                    picture: picture,
                    onAspectRatio: onAspectRatio,
                  )
                else if (videoTrack != null && onAspectRatio != null)
                  DecryptedVideo(
                    track: videoTrack!,
                    child: ShapeReportingVideo(
                      key: ObjectKey(videoTrack),
                      track: videoTrack!,
                      onAspectRatio: onAspectRatio!,
                    ),
                  )
                else if (videoTrack != null)
                  DecryptedVideo(
                    track: videoTrack!,
                    child: VideoTrackRenderer(
                      videoTrack!,
                      fit: VideoViewFit.contain,
                    ),
                  )
                else if (!showWatchButton && !isPaused)
                  AvatarPlaceholder(name: name, userId: userId),
                // Over the last frame, or in place of a first one: a share started
                // on a minimised window has no picture until the window is opened.
                if (isPaused && !showWatchButton) const SharePausedNotice(),
                if (showWatchButton) WatchStreamButton(onTap: onWatch),
                // What the share shows in the top left, who is watching in
                // the top right; the name gives way first.
                if (about != null || shareIdentity != null)
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        if (about case final about?)
                          Flexible(child: StreamAboutBadge(about: about)),
                        const Spacer(),
                        if (shareIdentity case final share?)
                          StreamWatchers(shareIdentity: share),
                      ],
                    ),
                  ),
                if (onView != null)
                  Positioned(
                    bottom: 12,
                    right: 12,
                    child: StreamViewButtons(
                      view: StreamView.inCall,
                      onView: onView!,
                      soundKey: soundKey,
                    ),
                  ),
                Positioned(
                  bottom: 12,
                  left: 12,
                  right: 12,
                  // Only someone else's share you are watching has receive
                  // stats; the poller does nothing for anything else.
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: StreamStatsPoller(
                      track: isWatching ? videoTrack : null,
                      rustShare: isWatching && picture != null
                          ? shareIdentity
                          : null,
                      // Only the badge reads them, and only when the
                      // sharer does not say what it sends.
                      active: sentQuality == null,
                      builder: (context, stats) => Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          Flexible(
                            child: ParticipantNameBadge(
                              name: name,
                              isMicEnabled: isMicEnabled,
                              isMuted: isMuted,
                              isPushToTalkIdle: isPushToTalkIdle,
                              isClipping: isClipping,
                              cs2Mark: cs2Mark,
                              isDeafened: isDeafened,
                              isScreenshare: isScreenshare,
                            ),
                          ),
                          StreamQualityBadge(stats: stats, sent: sentQuality),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
